module StrongJobs
  class Error < StandardError; end
end

require_relative "strong_jobs/version"
require_relative "strong_jobs/signature"
require_relative "strong_jobs/source_file"
