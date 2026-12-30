require_relative "test_helper"

class CheckerTest < Minitest::Test
  include Helpers

  # Jobs already in the queue

  def test_adding_a_required_argument
    finding = check("user", "user, account", calls: "ExportJob.perform_later(user)").first
    assert_equal "ExportJob", finding.job
    assert_equal [:queue], finding.problems.map(&:where)
    assert_equal "ArgumentError: wrong number of arguments (given 1, expected 2)", finding.problems.first.error
    assert_equal "app/models/user.rb:3", "#{finding.problems.first.calls.first.path}:#{finding.problems.first.calls.first.line}"
  end

  def test_removing_an_argument
    assert_equal [%i[queue extra_arguments]], problems("user, format", "user", calls: "ExportJob.perform_later(1, 2)", new_calls: "")
  end

  def test_removing_a_keyword
    assert_equal [%i[queue unknown_keywords]], problems("id:, format: 1", "id:", calls: "ExportJob.perform_later(id: 1, format: 2)", new_calls: "")
  end

  def test_adding_a_required_keyword
    assert_equal [%i[queue missing_keywords]], problems("id:", "id:, format:", calls: "ExportJob.perform_later(id: 1)")
  end

  def test_swapping_arguments
    assert_equal [%i[queue reordered]], problems("user, account", "account, user", calls: "ExportJob.perform_later(a, b)", new_calls: "")
  end

  def test_renaming_an_argument_is_safe
    assert_empty problems("user, collection", "user, board", calls: "ExportJob.perform_later(a, b)")
  end

  def test_removing_an_argument_nobody_sends_is_safe
    assert_empty problems("user, format = nil", "user", calls: "ExportJob.perform_later(1)")
  end

  def test_without_visible_calls_it_uses_the_old_method
    assert_equal [%i[queue missing_arguments]], problems("user", "user, account")
    assert_equal [%i[queue extra_arguments]], problems("user, format = nil", "user")
  end

  def test_with_a_call_it_cannot_read_it_uses_the_old_method
    assert_equal [%i[queue extra_arguments]],
                 problems("user, format = nil", "user", calls: "ExportJob.perform_later(1); ExportJob.perform_later(*args)")
  end

  def test_with_the_class_passed_around_it_uses_the_old_method
    assert_equal [%i[queue extra_arguments]],
                 problems("user, format = nil", "user", calls: "ExportJob.perform_later(1); run(ExportJob)")
  end

  # Servers still running the old code

  def test_sending_a_new_optional_argument_in_the_same_deploy
    assert_equal [%i[old_server extra_arguments]],
                 problems("user", "user, format = nil", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, 2)")
  end

  def test_sending_a_new_optional_keyword_in_the_same_deploy
    assert_equal [%i[old_server unknown_keywords]],
                 problems("id:", "id:, format: nil", calls: "ExportJob.perform_later(id: 1)", new_calls: "ExportJob.perform_later(id: 1, format: 2)")
  end

  def test_first_deploy_accepting_an_argument_is_safe
    assert_empty problems("user", "user, format = nil", calls: "ExportJob.perform_later(1)")
  end

  def test_second_deploy_sending_it_is_safe
    assert_empty problems("user, format = nil", "user, format = nil", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, 2)")
  end

  def test_no_longer_sending_a_required_argument
    assert_equal [%i[old_server missing_arguments]],
                 problems("user, format", "user, format = nil", calls: "ExportJob.perform_later(1, 2)", new_calls: "ExportJob.perform_later(1)")
  end

  def test_starting_to_send_options_it_cannot_read
    findings = check("user", "user, format: nil", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, **options)")
    assert_equal [%i[old_server extra_arguments]], findings.first.problems.map { |p| [p.where, p.kind] }
    assert_includes StrongJobs::Report.new(findings).to_s, "Servers still running the old code may break"
  end

  def test_options_it_could_never_read_are_not_blamed_on_this_change
    assert_empty problems("user, **options", "user, format: nil, **options", calls: "ExportJob.perform_later(1, **options)")
  end

  def test_both_problems_at_once
    assert_equal [%i[queue missing_arguments], %i[old_server extra_arguments]],
                 problems("user", "user, account", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, 2)")
  end

  def test_names_every_argument_to_add_or_remove
    problem = check("a:, b:", "c: nil, a: nil, b: nil", calls: "ExportJob.perform_later(a: 1, b: 2)", new_calls: "ExportJob.perform_later(c: 1)").first.problems.first
    assert_equal [%i[a b], %i[c]], [problem.missing, problem.extra]
    problem = check("user", "user, format: nil", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, format: 2)").first.problems.first
    assert_equal [[], %i[format]], [problem.missing, problem.extra]
  end

  # Ways to queue a job

  def test_ways_to_queue_a_job
    ["ExportJob.set(wait: 1.week).perform_later(1)", "::ExportJob.perform_later(1)", "ActiveJob.perform_all_later(ExportJob.new(1))",
     "ExportJob.new(1).enqueue", "ids.map { |id| ExportJob.perform_later(id) }"].each do |call|
      assert_equal 1, check("user", "user, account", calls: call).first.problems.first.calls.size, call
    end
  end

  def test_a_job_that_queues_itself
    app = ->(params) { codebase("class ExportJob < ApplicationJob\n def perform(#{params}) = self.class.set(wait: 5).perform_later(1)\nend") }
    assert_equal 1, StrongJobs::Checker.new(app.("a"), app.("a, b")).findings.first.problems.first.calls.size
  end

  def test_jobs_that_only_run_now_are_skipped
    assert_empty problems("user", "user, account", calls: "ExportJob.perform_now(1); ExportJob.new(1).perform_now")
  end

  # Finding jobs

  def test_parent_and_child_are_reported_once
    app = ->(params) do
      codebase("class BaseJob < ActiveJob::Base\n def perform(#{params}); end\nend\nmodule Admin\n class ChildJob < BaseJob; end\nend\nAdmin::ChildJob.perform_later(1)")
    end
    findings = StrongJobs::Checker.new(app.("a"), app.("a, b")).findings
    assert_equal ["BaseJob"], findings.map(&:job)
    assert_equal 1, findings.first.problems.first.calls.size
  end

  def test_perform_from_a_module
    app = ->(params) { codebase("module Runs\n def perform(#{params}); end\nend\nclass ExportJob < ApplicationJob\n include Runs\nend") }
    assert_equal 1, StrongJobs::Checker.new(app.("a"), app.("a, b")).findings.size
  end

  def test_other_classes_are_ignored
    app = ->(params) { codebase("class Export\n def perform(#{params}); end\nend\nclass UserMailer < ApplicationMailer\n def hi(#{params}); end\nend") }
    assert_empty StrongJobs::Checker.new(app.("a"), app.("a, b")).findings
  end

  def test_an_application_job_that_is_not_an_active_job
    app = ->(parent, params) { codebase("class ApplicationJob#{parent}\nend\nclass ExportJob < ApplicationJob\n def perform(#{params}); end\nend") }
    assert_empty StrongJobs::Checker.new(app.("", "event"), app.("", "a, b")).findings
    assert_empty StrongJobs::Checker.new(app.("", "event"), app.(" < ActiveJob::Base", "a, b")).findings
    assert_equal 1, StrongJobs::Checker.new(app.(" < ActiveJob::Base", "event"), app.(" < ActiveJob::Base", "a, b")).findings.size
  end

  def test_new_and_deleted_jobs_are_ignored
    job = codebase("class ExportJob < ApplicationJob\n def perform(a); end\nend")
    assert_empty StrongJobs::Checker.new(job, codebase("")).findings
    assert_empty StrongJobs::Checker.new(codebase(""), job).findings
  end

  # Queued in ways that are easy to miss

  def test_a_value_that_would_arrive_inside_a_hash
    assert_equal [%i[queue hashed]], problems("user:", "user", calls: "ExportJob.perform_later(user: 1)", new_calls: "")
    assert_empty problems("user:", "options", calls: "ExportJob.perform_later(user: 1)", new_calls: "")
  end

  def test_perform_now_does_not_hide_other_ways_to_queue
    ["ExportJob.public_send(:perform_later, 1)", "ExportJob.method(:perform_later)", "'ExportJob'.constantize.perform_later(1)",
     "ExportJob.send(name, 1)", "job = ExportJob.set(wait: 5)", "ExportJob.__send__('perform_later', 1)"].each do |call|
      assert_equal [%i[queue missing_arguments]], problems("user", "user, account", calls: "ExportJob.perform_now(1); #{call}"), call
    end
  end

  def test_public_send_is_read_like_a_normal_call
    problem = check("user", "user, format = nil", calls: "ExportJob.public_send(:perform_later, 1)",
                    new_calls: "ExportJob.public_send(:perform_later, 1, 2)").first.problems.first
    assert_equal [:old_server, [:format]], [problem.where, problem.extra]
    assert_empty problems("user", "user, account", calls: "ExportJob.public_send(:perform_now, 1)")
  end

  def test_a_job_that_was_only_run_now_and_is_now_queued
    assert_equal [%i[old_server extra_arguments]],
                 problems("user", "user, format = nil", calls: "ExportJob.perform_now(1)", new_calls: "ExportJob.perform_later(1, 2)")
    assert_equal [%i[old_server extra_arguments]],
                 problems("user", "user, account", calls: "ExportJob.perform_now(1)", new_calls: "ExportJob.perform_later(1, 2)")
  end

  # Arguments

  def test_rest_arguments
    assert_empty problems("user", "user, *rest", calls: "ExportJob.perform_later(1)")
    assert_equal [%i[old_server extra_arguments]],
                 problems("user", "user, *rest", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, 2)")
    assert_equal [%i[queue missing_arguments], %i[queue extra_arguments]], problems("*args", "user")
    assert_equal [%i[queue extra_arguments]], problems("user, *rest", "user")
    assert_empty problems("a, *rest, b", "a, b, *rest", calls: "ExportJob.perform_later(1, 2)")
  end

  def test_calls_that_never_worked_are_left_out
    # The first call was already broken before this change, and the second is broken by itself in the new code.
    assert_empty problems("user", "user, a = nil, b = nil", calls: "ExportJob.perform_later(1); ExportJob.perform_later")
    assert_empty problems("user", "user, format = nil", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, 2, 3)")
    assert_equal ["ArgumentError: wrong number of arguments (given 1, expected 2)"],
                 check("user", "user, account", calls: "ExportJob.perform_later(1); ExportJob.perform_later").first.problems.map(&:error)
  end

  def test_different_problems_are_all_kept_and_repeats_are_not
    two = check("a, b = 1, c = 2", "a", calls: "ExportJob.perform_later(1, 2); ExportJob.perform_later(1, 2, 3); ExportJob.perform_later(4, 5)", new_calls: "")
    assert_equal [[:b], %i[b c]], two.first.problems.map(&:extra)
  end

  # Where perform is defined

  def test_class_methods_are_not_perform
    ["class << self\n def perform(%s); end\n end", "def self.perform(%s); end"].each do |method|
      app = ->(params) { codebase("class ExportJob < ApplicationJob\n def perform(a); end\n #{format(method, params)}\nend") }
      assert_empty StrongJobs::Checker.new(app.("a"), app.("a, b")).findings, method
    end
  end

  def test_methods_after_class_self_still_count
    app = ->(params) { codebase("class ExportJob < ApplicationJob\n class << self\n def x; end\n end\n def perform(#{params}); end\nend") }
    assert_equal 1, StrongJobs::Checker.new(app.("a"), app.("a, b")).findings.size
  end

  def test_a_prepended_perform_runs_first
    app = ->(params) { codebase("module Wrap\n def perform(#{params}); end\nend\nclass ExportJob < ApplicationJob\n prepend Wrap\n def perform(*args); end\nend") }
    assert_equal 1, StrongJobs::Checker.new(app.("a"), app.("a, b")).findings.size
  end

  def test_an_included_perform_does_not_replace_the_jobs_own
    app = ->(params) { codebase("module Runs\n def perform(#{params}); end\nend\nclass ExportJob < ApplicationJob\n include Runs\n def perform(*args); end\nend") }
    assert_empty StrongJobs::Checker.new(app.("a"), app.("a, b")).findings
  end

  def test_modules_and_classes_that_lead_back_to_themselves
    app = ->(params) do
      codebase("module A\n include B\nend\nmodule B\n include A\nend\nclass ExportJob < ApplicationJob\n include A\nend\n" \
               "class LoopJob < LoopJob\n def perform(#{params}); end\nend")
    end
    assert_empty StrongJobs::Checker.new(app.("a"), app.("a, b")).findings
  end

  def test_a_parent_that_is_not_in_the_app
    app = ->(params) { codebase("class ExportJob < SomeGem::BaseJob\n def perform(#{params}); end\nend\nclass Plain < SomeGem::Thing\n def perform(a); end\nend") }
    checker = StrongJobs::Checker.new(app.("a"), app.("a, b"))
    assert_empty checker.findings
    assert_equal ["Skipped ExportJob: its parent class SomeGem::BaseJob isn't in this repo, so strong_jobs can't tell if it's an Active Job."], checker.warnings
  end

  def test_reordering_only_counts_for_values_that_are_sent
    assert_empty problems("a, b = nil, c = nil", "a, c = nil, b = nil", calls: "ExportJob.perform_later(1)")
    assert_equal [%i[queue reordered]], problems("a, b = nil, c = nil", "a, c = nil", calls: "ExportJob.perform_later(1, 2)", new_calls: "")
    assert_equal [%i[queue reordered]], problems("a, b", "b, *rest", calls: "ExportJob.perform_later(1, 2)", new_calls: "")
  end

  def test_values_land_in_the_order_the_arguments_are_written
    three = "ExportJob.perform_later(1, 2, 3)"
    assert_equal [%i[queue reordered]], problems("a, b = nil, c", "a, c, b = nil", calls: three, new_calls: "")
    assert_empty problems("a, b = nil, c", "a, c, b = nil", calls: "ExportJob.perform_later(1, 2)")
    assert_empty problems("a, b, c", "a, b = nil, c", calls: three)
    assert_equal [%i[queue reordered]], problems("a, *rest, b", "a, b, *rest", calls: three, new_calls: "")
  end

  def test_a_value_that_lands_in_a_different_argument
    old_job = check("user", "account, user: nil", calls: "ExportJob.perform_later(1)", new_calls: "").first.problems.first
    assert_equal [:queue, "No error, but the value for `user` would land in `account`"], [old_job.where, old_job.error]
    new_job = check("user", "account, user: nil", calls: "", new_calls: "ExportJob.perform_later(1)").first.problems.find { |p| p.where == :old_server }
    assert_equal "No error, but the value for `account` would land in `user`", new_job.error
    assert_empty problems("user", "account, format: nil", calls: "ExportJob.perform_later(1)")
  end

  def test_keywords_that_become_a_hash_count_as_a_value
    assert_empty problems("a", "a = nil, b = nil", calls: "ExportJob.perform_later(a: 1)")
    assert_empty problems("a, b", "a, b: nil", calls: "ExportJob.perform_later(1, b: 2)", new_calls: "")
    assert_equal [%i[queue reordered]], problems("a, b", "b, a", calls: "ExportJob.perform_later(1, c: 2)", new_calls: "")
  end

  def test_only_names_arguments_that_were_sent
    problem = check("a, b = nil, c", "a", calls: "ExportJob.perform_later(1, 2)", new_calls: "").first.problems.first
    assert_equal [:c], problem.extra
  end

  def test_starting_to_send_a_list_it_cannot_read
    assert_equal [%i[old_server extra_arguments]],
                 problems("user", "user, *rest", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, *more)")
  end

  def test_keywords_that_become_one_hash_are_not_called_extra
    problem = check("user, format: nil", "user, options, extra", calls: "ExportJob.perform_later(1, format: 2)", new_calls: "").first.problems.first
    assert_equal [[:extra], []], [problem.missing, problem.extra]
  end

  # Calls and methods with ** in them

  def test_starting_to_send_options
    findings = check("user", "user, **options", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(1, **opts)")
    problem = findings.first&.problems&.first
    assert_equal [:old_server, "ArgumentError: wrong number of arguments (given 2, expected 1)"], [problem&.where, problem&.error]
    assert_includes StrongJobs::Report.new(findings).to_s, "may break"
  end

  def test_no_longer_accepting_any_options
    ["", "ExportJob.perform_later(1, **opts)"].each do |call|
      { "user, format: nil" => "ArgumentError: unknown keywords", "user" => "ArgumentError: wrong number of arguments (given 2, expected 1)" }.each do |new, error|
        findings = check("user, **options", new, calls: call, new_calls: "")
        assert_equal [error], findings.flat_map(&:problems).map(&:error), "#{new} with #{call}"
        text = StrongJobs::Report.new(findings).to_s
        assert_includes text, "may break"
        assert_includes text, "add a new job class"
        refute_includes text, "``"
      end
    end
    assert_empty problems("user, **options", "user, format: nil", calls: "ExportJob.perform_later(1, format: 2)")
    assert_empty problems("(a, b), **options", "(a, b), options = {}", new_calls: "")
  end

  def test_visible_arguments_are_checked_even_if_older_calls_were_unclear
    { "format: 2, **opts" => "user, format: nil", "2, **opts" => "user, format = nil", "2, *more" => "user, format = nil" }.each do |added, new|
      old_call = "ExportJob.perform_later(1, #{added.split(", ").last})"
      found = check("user", new, calls: old_call, new_calls: "ExportJob.perform_later(1, #{added})").flat_map(&:problems).select { |p| p.where == :old_server }
      assert_equal [[:extra_arguments, [:format]]], found.map { |p| [p.kind, p.extra] }, added
      assert_equal 1, found.first.calls.size
    end
    assert_equal [%i[old_server unknown_keywords]],
                 problems("user, size:", "user, size:, format: nil", calls: "ExportJob.perform_later(1, **opts)", new_calls: "ExportJob.perform_later(1, format: 2, **opts)")
  end

  def test_what_a_list_might_hold_is_not_called_missing_or_extra
    assert_empty problems("user, account", "user, account, format: nil", calls: "ExportJob.perform_later(*list)")
    assert_empty problems("user, account = nil", "user, account = nil, format = nil", calls: "ExportJob.perform_later(1, **opts)")
  end

  def test_options_that_arrive_as_one_hash
    assert_equal [%i[queue missing_arguments]], problems("options", "options, format: nil", calls: "ExportJob.perform_later(**opts)", new_calls: "")
    assert_equal [%i[old_server missing_arguments]], problems("options, format: nil", "options", new_calls: "ExportJob.perform_later(**opts)").select { |where, _| where == :old_server }
  end

  # A failed perform_now goes in the queue if the job is retried

  def test_retried_jobs_wait_in_the_queue
    job = ->(params, body, parent = "ApplicationJob") { "class ExportJob < #{parent}\n #{body}\n def perform(#{params}); end\nend" }
    ways = {
      "its own" => { job: ["retry_on Timeout::Error"] },
      "retry_job" => { job: ["rescue_from(Timeout::Error) { retry_job }"] },
      "parent" => { job: ["", "BaseJob"], "app/jobs/base_job.rb" => "class BaseJob < ApplicationJob\n retry_on Timeout::Error\nend" },
      "ApplicationJob" => { job: [""], "app/jobs/application_job.rb" => "class ApplicationJob < ActiveJob::Base\n retry_on Timeout::Error\nend" },
      "concern" => { job: ["include Retries"], "app/jobs/concerns/retries.rb" => "module Retries\n extend ActiveSupport::Concern\n included do\n  retry_on Timeout::Error\n end\nend" },
      "hook" => { job: ["include Retries"], "lib/retries.rb" => "module Retries\n def self.included(base) = base.retry_on(Timeout::Error)\nend" }
    }
    ways.each do |name, files|
      body, parent = files[:job]
      app = lambda do |params, call|
        codebase(files.except(:job).merge("app/jobs/export_job.rb" => job.(params, body, *parent), "app/models/user.rb" => call))
      end
      kinds = ->(old, new) { StrongJobs::Checker.new(old, new).findings.flat_map(&:problems).map { |p| [p.where, p.kind] } }
      ["ExportJob.perform_now(1)", "ExportJob.new(1).perform_now"].each do |call|
        assert_equal [%i[queue missing_arguments]], kinds.(app.("user", call), app.("user, account", call)), "#{name}: #{call}"
      end
      assert_equal [%i[old_server extra_arguments]],
                   kinds.(app.("user", "ExportJob.perform_now(1)"), app.("user, format = nil", "ExportJob.perform_now(1, 2)")), name
      assert_empty kinds.(app.("user", "ExportJob.new(1).perform"), app.("user, account", "ExportJob.new(1, 2).perform")), name
    end
  end
end
