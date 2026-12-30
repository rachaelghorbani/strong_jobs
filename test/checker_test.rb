require_relative "test_helper"

class CheckerTest < Minitest::Test
  include Helpers

  # Jobs already in the queue

  def test_adding_a_required_argument
    finding = check("user", "user, account", calls: "ExportJob.perform_later(user)").first
    assert_equal "ExportJob", finding.job
    assert_equal [:queue], finding.problems.map(&:where)
    assert_equal "ArgumentError: wrong number of arguments (given 1, expected 2)", finding.problems.first.error
    assert_equal "app/models/user.rb:3", "#{finding.problems.first.call.path}:#{finding.problems.first.call.line}"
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
      assert check("user", "user, account", calls: call).first.problems.first.call, call
    end
  end

  def test_a_job_that_queues_itself
    app = ->(params) { codebase("class ExportJob < ApplicationJob\n def perform(#{params}) = self.class.set(wait: 5).perform_later(1)\nend") }
    assert StrongJobs::Checker.new(app.("a"), app.("a, b")).findings.first.problems.first.call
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
    assert findings.first.problems.first.call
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
end
