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
      # Before Ruby 3.4, `...` could turn keywords into a hash for the argument before it.
      next if RUBY_VERSION < "3.4" && params == "a, ..." && call.match?(/\A[kj]:/)

      signature = StrongJobs::Signature.from(Prism.parse("def perform(#{params}); end").value.statements.body.first)
      arguments = StrongJobs::Arguments.from(Prism.parse("x(#{call})").value.statements.body.first.arguments&.arguments || [])
      expected = error_from_active_job(params, call)
      actual = signature.problem_with(arguments)&.last
      expected ? assert_equal(expected, actual, "perform(#{params}) called with (#{call})") : assert_nil(actual, "perform(#{params}) called with (#{call})")
    end
  end

  def test_arguments_stay_in_the_order_they_are_written
    node = Prism.parse("def perform(a, b = 0, *rest, c); end").value.statements.body.first
    assert_equal %i[a b c], StrongJobs::Signature.from(node).positional
  end

  # Runs each method for real, and compares where the values end up.
  def test_values_land_where_ruby_puts_them
    ["a", "a, b = 0", "a, b = 0, c", "a = 0, b = 0, c", "a, *r", "a, *r, b", "a, b = 0, *r, c", "*r, a", "a = 0, *r, b, c", "*r"].each do |params|
      signature = StrongJobs::Signature.from(Prism.parse("def perform(#{params}); end").value.statements.body.first)
      object = Object.new
      object.instance_eval("def perform(#{params}) = binding")
      (signature.required.size..signature.max.clamp(..5)).each do |count|
        values = (1..count).to_a
        found = object.perform(*values)
        actual = values.map { |v| (found.local_variables - [:r]).find { |name| found.local_variable_get(name) == v } }
        assert_equal actual, signature.filled(count), "perform(#{params}) with #{count}"
      end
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
