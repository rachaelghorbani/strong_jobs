require_relative "test_helper"
require "active_job"

# Checks our reading of Ruby's rules against Ruby and Active Job themselves.
class SignatureTest < Minitest::Test
  PARAMS = ["", "a", "a, b", "a, b = 1", "a = 1", "*r", "a, *r", "a, *r, z", "k:", "k: 1", "a, k:", "a, k: 1", "k:, j:", "a, k:, j: 1",
            "**o", "a, **o", "k:, **o", "*r, k: 1", "...", "a, ..."].freeze
  CALLS = ["", "1", "1, 2", "1, 2, 3", "k: 1", "1, k: 1", "1, 2, k: 1", "k: 1, j: 2", "1, k: 1, j: 2", "j: 1", "1, {k: 1}"].freeze

  class Job < ActiveJob::Base
    self.logger = nil
  end

  def test_matches_what_active_job_does
    PARAMS.product(CALLS).each do |params, call|
      signature = StrongJobs::Signature.from(Prism.parse("def perform(#{params}); end").value.statements.body.first)
      arguments = StrongJobs::Arguments.from(Prism.parse("x(#{call})").value.statements.body.first.arguments&.arguments || [])
      expected = error_from_active_job(params, call)
      actual = signature.problem_with(arguments)&.last
      expected ? assert_equal(expected, actual, "perform(#{params}) called with (#{call})") : assert_nil(actual, "perform(#{params}) called with (#{call})")
    end
  end

  private

  # Saves the job as the queue would, then loads and runs it.
  def error_from_active_job(params, call)
    job = Class.new(Job) { class_eval("def self.name = 'SignatureTest::SavedJob'; def perform(#{params}); end") }
    self.class.send(:remove_const, :SavedJob) if self.class.const_defined?(:SavedJob, false)
    self.class.const_set(:SavedJob, job)
    ActiveJob::Base.execute(eval("job.new(#{call})").serialize)
    nil
  rescue ArgumentError => e
    "ArgumentError: #{e.message}"
  end
end
