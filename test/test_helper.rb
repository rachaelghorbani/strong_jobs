$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "strong_jobs"
require "minitest/autorun"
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
end
