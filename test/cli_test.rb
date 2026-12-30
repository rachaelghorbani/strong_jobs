require_relative "test_helper"

class CLITest < Minitest::Test
  include Helpers

  def setup
    @dir = Dir.mktmpdir
    git "init", "-q", "-b", "main"
    write "app/jobs/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
    write "app/models/user.rb", "ExportJob.perform_later(user)\n"
    commit
    git "checkout", "-q", "-b", "change"
  end

  def teardown = FileUtils.remove_entry(@dir)

  def test_no_changes
    assert_equal [0, "No unsafe job argument changes found.\n", ""], run_cli("check")
  end

  def test_changes_that_are_not_committed
    change_job "user, account"
    code, out, = run_cli("check")
    assert_equal 1, code
    assert_equal <<~TEXT, out
      ExportJob  app/jobs/export_job.rb:2

        - perform(user)
        + perform(user, account)

        Jobs already in the queue will break when the new code runs them:
          ArgumentError: wrong number of arguments (given 1, expected 2)
            queued at app/models/user.rb:1

        Safe way:
          1. In this deploy, let perform accept `account` with a default value, but don't send it yet.
          2. In the next deploy, start sending it.

      1 unsafe job change found.
    TEXT
  end

  def test_two_safe_deploys
    change_job "user, format = nil"
    assert_equal 0, run_cli("check").first
    commit
    write "app/models/user.rb", "ExportJob.perform_later(user, 'csv')\n"
    commit
    assert_equal 0, run_cli("check", "--base", "HEAD~1", "--head", "HEAD").first

    code, out, = run_cli("check")
    assert_equal 1, code
    assert_includes out, "Servers still running the old code will break"
  end

  def test_newer_work_on_main_is_not_blamed_on_the_branch
    write "README", "x"
    commit
    git "checkout", "-q", "main"
    change_job "user, account"
    commit
    git "checkout", "-q", "change"
    assert_equal 0, run_cli("check").first
  end

  def test_a_job_moved_to_a_new_untracked_file
    FileUtils.rm File.join(@dir, "app/jobs/export_job.rb")
    write "app/jobs/reports/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(user, account)\n  end\nend\n"
    assert_includes run_cli("check")[1], "app/jobs/reports/export_job.rb:2"
  end

  def test_ignore
    change_job "user, account"
    assert_equal 0, run_cli("check", "--ignore", "ExportJob").first
  end

  def test_when_it_cannot_run
    assert_equal 2, run_cli("check", "--base", "nope").first
    assert_equal 2, run_cli("check", "--wat").first
    assert_equal 2, run_cli.first
    write "app/jobs/export_job.rb", "class ExportJob <"
    code, _, err = run_cli("check")
    assert_equal 2, code
    assert_includes err, "app/jobs/export_job.rb has a syntax error"
    Dir.mktmpdir { |empty| assert_equal 2, StrongJobs::CLI.new(["check"], directory: empty, out: StringIO.new, err: StringIO.new).run }
  end

  def test_folders_inside_app_are_not_skipped
    %w[features test vendor spec].each do |folder|
      write "app/jobs/#{folder}/sync_#{folder}_job.rb", "class Sync#{folder.capitalize}Job < ApplicationJob\n  def perform(user)\n  end\nend\n"
    end
    write "spec/dummy/app/jobs/dummy_job.rb", "class DummyJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
    commit
    git "branch", "-f", "main"
    Dir.glob("{app,spec}/**/*_job.rb", base: @dir).each { |path| write path, File.read(File.join(@dir, path)).sub("(user)", "(user, account)") }
    out = run_cli("check")[1]
    %w[Features Test Vendor Spec].each { |name| assert_includes out, "Sync#{name}Job" }
    refute_includes out, "DummyJob"
  end

  private

  def run_cli(*arguments)
    out, err = StringIO.new, StringIO.new
    code = StrongJobs::CLI.new(arguments, directory: @dir, out:, err:).run
    [code, out.string, err.string]
  end

  def change_job(params) = write("app/jobs/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(#{params})\n  end\nend\n")

  def write(path, text)
    path = File.join(@dir, path)
    FileUtils.mkdir_p File.dirname(path)
    File.write path, text
  end

  def commit
    git "add", "-A"
    git "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-qm", "x"
  end

  def git(*arguments) = system("git", "-C", @dir, *arguments, exception: true)
end
