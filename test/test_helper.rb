$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "strong_jobs"
require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require "fileutils"
require "stringio"

module Helpers
  def codebase(files)
    files = { "app/jobs/export_job.rb" => files } if files.is_a?(String)
    StrongJobs::Codebase.new(files.map { |path, source| StrongJobs::SourceFile.new(path, source) })
  end

  # Builds both versions of an app with one job, and what calls it.
  def check(old, new, calls: "", new_calls: calls)
    app = ->(params, code) do
      codebase("app/jobs/export_job.rb" => "class ExportJob < ApplicationJob\n def perform(#{params}); end\nend",
               "app/models/user.rb" => "class User\n def go\n #{code}\n end\nend")
    end
    StrongJobs::Checker.new(app.(old, calls), app.(new, new_calls)).findings
  end

  def problems(...) = check(...).flat_map(&:problems).map { |p| [p.where, p.kind] }

  def report(...) = StrongJobs::Report.new(check(...)).to_s
end

# A real git repository in a temporary folder.
module TestRepository
  def setup
    @dir = Dir.mktmpdir
    git "init", "-q", "-b", "main"
  end

  def teardown = FileUtils.remove_entry(@dir)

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
    git "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "x"
  end

  def git(*arguments) = system("git", "-C", @dir, *arguments, exception: true)

  # Commits everything, and makes it the starting point for the next check.
  def commit_to_main
    commit
    git "branch", "-f", "main"
  end
end
