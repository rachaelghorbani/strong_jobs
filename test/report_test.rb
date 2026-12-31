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
    assert_includes text, "the arguments are in a different order"
    assert_includes text, "add a new job class"
  end

  def test_an_argument_that_becomes_a_keyword_or_the_reverse
    [report("user", "user:", calls: "ExportJob.perform_later(1)", new_calls: "ExportJob.perform_later(user: 1)"),
     report("user:", "user", calls: "ExportJob.perform_later(user: 1)", new_calls: "ExportJob.perform_later(1)"),
     # Sure, commit c6bdf49f1
     report("account, user = nil", "account, user: nil", calls: "ExportJob.perform_later(1, 2)", new_calls: "ExportJob.perform_later(1, user: 2)")].each do |text|
      assert_includes text, "One method can't take `user` both ways"
      assert_includes text, "a new job class"
      refute_includes text, "with a default value"
    end
  end

  def test_arguments_without_a_usable_name
    [report("*args", "user", calls: "ExportJob.perform_later(1, 2)"), report("*args", "user"),
     report("user", "user, (a, b)", calls: "ExportJob.perform_later(1)")].each do |text|
      refute_includes text, "deploy, ."
      assert_includes text, "add a new job class"
    end
  end

  def test_options_sent_as_one_hash
    text = report("user, opts", "user, opts, extra", calls: "ExportJob.perform_later(1, k: 1)", new_calls: "")
    assert_includes text, "let perform accept `extra` with a default value"
    refute_match(/`opts`|`k`/, text)

    text = report("user, format: nil", "user", calls: "ExportJob.perform_later(1, format: 2)", new_calls: "")
    assert_includes text, "give `format` a default value, and keep sending it"
  end

  def test_arguments_that_move_get_a_new_job_class
    [report("user", "account, user", calls: "ExportJob.perform_later(1)"),
     report("user, format", "format", calls: "ExportJob.perform_later(1, 2)")].each do |text|
      assert_includes text, "same order"
      refute_includes text, "a default value"
    end
  end

  def test_the_new_job_class_is_not_queued_until_every_server_has_it
    text = report("a, b", "b, a", calls: "ExportJob.perform_later(1, 2)")
    assert_operator text.index("Don't queue it yet"), :<, text.index("In the next deploy, queue the new job")
  end

  def test_shows_every_place_that_queues_the_job
    text = report("user", "user, account", calls: "ExportJob.perform_later(1)\nExportJob.perform_later(2)\nExportJob.perform_later(3); ExportJob.perform_later(4)")
    assert_equal ["app/models/user.rb:3", "app/models/user.rb:4", "app/models/user.rb:5"], text.scan(/queued at (\S+)/).flatten
  end

  def test_an_argument_that_cannot_have_a_default
    text = report("*rest, user", "*rest, user, account", calls: "ExportJob.perform_later(1)")
    assert_includes text, "add a new job class"
    refute_includes text, "a default value"
  end

  def test_an_optional_argument_before_a_required_one_needs_a_new_job_class
    [["a, b = nil, c", "a, b, c", "1, 2"], ["a, b = nil, c", "a", "1, 2, 3"], ["a, b = nil", "a, b = nil, c", "1"]].each do |old, new, values|
      text = report(old, new, calls: "ExportJob.perform_later(#{values})", new_calls: "")
      assert_includes text, "add a new job class", new
      refute_includes text, "a default value", new
    end
  end

  # From Diaspora (482cbe7f) and Feedbin (a7113444): the old values can't be used as the new arguments.
  def test_an_argument_that_may_have_been_replaced
    text = report("type, id", "report_id", calls: "ExportJob.perform_later(1, 2)", new_calls: "ExportJob.perform_later(1)")
    assert_includes text, "Safe way: If `report_id` holds a different value than `type` did, use a new job class. " \
                          "If it's just a new name, follow these steps:\n    1. In this deploy, give `id` a default value"

    text = report("after_id, finish_id, size", "batch, schedule", calls: "ExportJob.perform_later(1, 2, 3)", new_calls: "")
    assert_includes text, "If `batch` and `schedule` hold different values than `after_id` and `finish_id` did, use a new job class. " \
                          "If they're just new names, follow these steps:"
  end

  def test_arguments_that_keep_their_names_need_no_hint
    [report("user", "user, account", calls: "ExportJob.perform_later(1)"),
     report("user, format", "user", calls: "ExportJob.perform_later(1, 2)"),
     report("user, format: nil", "user", calls: "ExportJob.perform_later(1, format: 2)")].each do |text|
      assert_includes text, "Safe way:\n"
    end
  end
end
