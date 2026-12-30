require_relative "test_helper"

class ReportTest < Minitest::Test
  include Helpers

  def test_adding_and_removing_together
    findings = check("a:", "b: nil, a: nil", calls: "ExportJob.perform_later(a: 1)", new_calls: "ExportJob.perform_later(b: 1)")
    assert_includes StrongJobs::Report.new(findings).to_s, <<-TEXT.chomp
  Safe way:
    1. In this deploy, let perform accept `b` with a default value, but don't send it yet. Also give `a` a default value, and keep sending it.
    2. In the next deploy, start sending it and stop sending `a`.
    3. Once the old jobs have run, remove `a` from perform.
    TEXT
  end

  def test_swapped_arguments
    findings = check("a, b", "b, a", calls: "ExportJob.perform_later(1, 2)")
    text = StrongJobs::Report.new(findings).to_s
    assert_includes text, "The arguments are in a different order"
    assert_includes text, "make a new job class"
  end
end
