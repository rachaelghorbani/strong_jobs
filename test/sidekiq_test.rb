require_relative "test_helper"

# Jobs written for Sidekiq directly, without Active Job.
class SidekiqTest < Minitest::Test
  include Helpers

  def test_both_directions
    assert_equal [%i[queue missing_arguments]], sidekiq("id", "id, format", calls: "ExportJob.perform_async(1)")
    assert_equal [%i[old_server extra_arguments]],
                 sidekiq("id", "id, format = nil", calls: "ExportJob.perform_async(1)", new_calls: "ExportJob.perform_async(1, 2)")
    assert_empty sidekiq("id", "id, format = nil", calls: "ExportJob.perform_async(1)")
  end

  def test_the_delay_is_not_an_argument
    ["perform_in(5, %s)", "perform_at(time, %s)", "set(queue: 'low').perform_in(5, %s)", "public_send(:perform_in, 5, %s)",
     "set(wait: 5).perform_async(%s)"].each do |call|
      send = ->(values) { "ExportJob.#{format(call, values)}" }
      assert_equal [%i[old_server extra_arguments]], sidekiq("id", "id, format = nil", calls: send.("1"), new_calls: send.("1, 2")), call
      assert_empty sidekiq("id, format = nil", "id", calls: send.("1")), call
    end
    # Counting the delay would make this look like two arguments, and hide the missing one.
    assert_equal [%i[queue missing_arguments]], sidekiq("id, format = nil", "id, format", calls: "ExportJob.perform_in(5, 1)", new_calls: "")
    assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "ExportJob.perform_async(1); ExportJob.perform_in(*list)")
  end

  def test_ways_to_be_a_sidekiq_job
    {
      "Sidekiq::Worker" => ["", "include Sidekiq::Worker"],
      "::Sidekiq::Job" => ["", "include ::Sidekiq::Job"],
      "with other modules" => ["", "include Comparable, Sidekiq::Job"],
      "parent" => ["class ApplicationJob\n include Sidekiq::Job\nend", "", " < ApplicationJob"],
      "module" => ["module Runs\n extend ActiveSupport::Concern\n included do\n include Sidekiq::Job\n end\nend", "include Runs"],
      "prepended module" => ["module Runs\n include Sidekiq::Job\nend", "prepend Runs"]
    }.each do |name, (setup, body, parent)|
      app = ->(params) { codebase("#{setup}\nclass ExportJob#{parent}\n #{body}\n def perform(#{params}); end\nend\nExportJob.perform_async(1)") }
      findings = StrongJobs::Checker.new(app.("id"), app.("id, format")).findings
      assert_equal ["ExportJob"], findings.map(&:job), name
      assert_equal 1, findings.first.problems.first.calls.size, name
    end
  end

  def test_a_job_that_queues_itself_again
    ["later { |delay| self.class.perform_in(delay, %s) }", "self.class.perform_async(%s)"].each do |call|
      app = ->(params, sent) { codebase("class ExportJob\n include Sidekiq::Job\n def perform(#{params})\n #{format(call, sent)}\n end\nend") }
      problems = StrongJobs::Checker.new(app.("event", "event"), app.("event, source = nil", "event, 1")).findings.flat_map(&:problems)
      assert_equal [[:old_server, [:source], 1]], problems.map { |p| [p.where, p.extra, p.calls.size] }, call
    end
  end

  def test_jobs_that_only_run_now_are_skipped
    ["ExportJob.new.perform(1)", "ExportJob.perform_inline(1)", "ExportJob.perform_sync(1)"].each do |call|
      assert_empty sidekiq("id", "id, format", calls: call), call
      assert_equal [%i[queue missing_arguments]], sidekiq("id", "id, format", calls: "#{call}; ExportJob.perform_async(1)"), call
    end
  end

  def test_an_object_that_is_not_queued_does_not_count_as_a_call
    assert_equal [%i[queue extra_arguments]], sidekiq("id = nil", "", calls: "job = ExportJob.new")
  end

  def test_a_plain_list_of_jobs
    assert_empty sidekiq("id, format = nil", "id", calls: "ExportJob.perform_bulk([[1], [2]])")
    problems = sidekiq_check("id", "id, format = nil", calls: "ExportJob.perform_bulk([[1]])", new_calls: "ExportJob.perform_bulk([\n[1],\n[1, 2]\n], batch_size: 5)").flat_map(&:problems)
    assert_equal [[:old_server, [:format]]], problems.map { |p| [p.where, p.extra] }
  end

  def test_a_list_of_jobs_it_cannot_read
    bulk = "ExportJob.perform_bulk(lists, batch_size: 100)"
    assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "ExportJob.perform_async(1); #{bulk}")
    assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "ExportJob.perform_async(1); Sidekiq::Client.push_bulk('class' => ExportJob, 'args' => list)")
    assert_empty sidekiq("id", "id, format = nil", calls: bulk)
  end

  def test_lists_built_in_a_block
    ["perform_bulk(ids.map { |id| [%s] })", "perform_bulk(ids.map do |id|\n name = id\n [%s]\n end, batch_size: 5)", "push_bulk(ids) { |id| [%s] }",
     "perform_bulk(ids.collect { |id| [%s] })", "perform_bulk(ids.filter_map { |id| [%s] })"].each do |call|
      send = ->(values) { "ExportJob.#{format(call, values)}" }
      ["id, 2", "id, size: 2", "id, 2, *more"].each do |values|
        assert_equal [%i[old_server extra_arguments]], sidekiq("id", "id, format = nil, *rest", calls: send.("id"), new_calls: send.(values)), send.(values)
      end
      assert_equal [%i[queue missing_arguments]], sidekiq("id, format = nil", "id, format", calls: send.("id"), new_calls: ""), call
      assert_empty sidekiq("id, format = nil", "id", calls: send.("id")), call
    end
  end

  def test_blocks_it_cannot_read
    ["perform_bulk([[1], *more])", "perform_bulk(ids.map { |id| next [id, 2] if id; [id] })", "perform_bulk(ids.map { |id| list(id) })", "perform_bulk(ids.map(&:list))",
     "perform_bulk(ids.map { |id| [id] }.compact)", "perform_bulk(ids.group_by { |id| [id] })", "perform_bulk(ids.map {})",
     "push_bulk(ids)", "push_bulk(ids, &block)", "push_bulk(ids) { |id| list(id) }", "push_bulk(ids) { |id| next [id, 2] if id; [id] }"].each do |call|
      assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "ExportJob.perform_async(1); ExportJob.#{call}"), call
    end
  end

  def test_forwarded_arguments_are_not_the_delay
    old = "ExportJob.perform_async(1)\n end\n def later(...)\n"
    assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "#{old} ExportJob.perform_in(...)")
    assert_equal [%i[queue extra_arguments]], sidekiq("id, format = nil", "id", calls: "#{old.sub("...", "delay, ...")} ExportJob.perform_in(delay, ...)")
    # Nothing but the forwarded arguments is dropped, so the call is dynamic with none we can see.
    file = StrongJobs::SourceFile.new("a.rb", "def later(...) = ExportJob.perform_in(...)")
    assert_equal [[0, true]], file.calls.map { |c| [c.arguments.count, c.arguments.dynamic] }
  end

  def test_an_active_job_and_a_sidekiq_job_that_share_perform
    app = lambda do |params, call|
      codebase("module Runs\n def perform(#{params}); end\nend\nclass RailsJob < ApplicationJob\n include Runs\nend\n" \
               "class PlainJob\n include Sidekiq::Job\n include Runs\nend\n#{call}")
    end
    findings = StrongJobs::Checker.new(app.("id, format: nil", "RailsJob.perform_later(1, format: 2); PlainJob.perform_async(1)"), app.("id", "")).findings
    assert_equal [["RailsJob", [%i[queue extra_arguments]]]], findings.map { |f| [f.job, f.problems.map { |p| [p.where, p.kind] }] }
  end

  def test_a_class_with_a_similar_name_is_not_sidekiqs
    app = ->(params) { codebase("module App\n module Sidekiq\n module Job; end\n end\n class ExportJob\n include Sidekiq::Job\n def perform(#{params}); end\n end\nend") }
    assert_empty StrongJobs::Checker.new(app.("id"), app.("id, format")).findings
  end

  def test_a_schedule_can_queue_it
    app = ->(params) { [StrongJobs::SourceFile.new("a.rb", "class ExportJob\n include Sidekiq::Job\n def perform(#{params}); end\nend"),
                        StrongJobs::ScheduleFile.new("config/schedule.yml", "export:\n  class: ExportJob\n  args: [1]")] }
    problem = StrongJobs::Checker.new(*["id", "id, format"].map { |p| StrongJobs::Codebase.new(app.(p)) }).findings.first.problems.first
    assert_equal ["config/schedule.yml"], problem.calls.map(&:path)
  end

  def test_keywords_it_could_never_be_sent_do_not_count
    assert_empty sidekiq("id, format: nil", "id")
    assert_empty sidekiq("id, **options", "id")
  end

  def test_keywords_arrive_as_one_hash
    assert_empty sidekiq("id, options", "id, settings", calls: "ExportJob.perform_async(1, user_id: 2)")
    ["user_id: 2", "'user_id' => 2", "user_id: 2, **opts", "**opts, user_id: 2"].each do |hash|
      problems = sidekiq_check("id", "id, options = nil", calls: "ExportJob.perform_async(1)", new_calls: "ExportJob.perform_async(1, #{hash})").flat_map(&:problems)
      assert_equal ["ArgumentError: wrong number of arguments (given 2, expected 1)"], problems.map(&:error), hash
      assert_equal [false], problems.flat_map(&:calls).map { |c| c.arguments.dynamic }, hash
    end
    findings = sidekiq_check("id", "id, options = nil", calls: "ExportJob.perform_async(1)", new_calls: "ExportJob.perform_async(1, **opts)")
    assert_includes StrongJobs::Report.new(findings).to_s, "may break"
    # Active Job still sends them as keywords.
    assert_equal [%i[queue unknown_keywords]], problems("id, size: 1", "id, format: 1", calls: "ExportJob.perform_later(1, size: 2)", new_calls: "")
  end

  private

  def sidekiq_check(old, new, calls: "", new_calls: calls)
    app = ->(params, code) do
      codebase("app/jobs/export_job.rb" => "class ExportJob\n include Sidekiq::Job\n def perform(#{params}); end\nend",
               "app/models/user.rb" => "class User\n def go\n #{code}\n end\nend")
    end
    StrongJobs::Checker.new(app.(old, calls), app.(new, new_calls)).findings
  end

  def sidekiq(...) = sidekiq_check(...).flat_map(&:problems).map { |p| [p.where, p.kind] }
end
