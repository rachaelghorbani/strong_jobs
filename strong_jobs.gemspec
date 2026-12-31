require_relative "lib/strong_jobs/version"

Gem::Specification.new do |spec|
  spec.name = "strong_jobs"
  spec.version = StrongJobs::VERSION
  spec.authors = ["Rachael Ghorbani"]
  spec.summary = "Catch job argument changes that break during a deploy"
  spec.description = "Compares your branch with main and warns when a change to an Active Job or Sidekiq job's arguments " \
                     "would break jobs already in the queue, or servers still running the old code."
  spec.homepage = "https://github.com/rachaelghorbani/strong_jobs"
  spec.license = "MIT"
  # Not published yet. This makes `gem push` refuse to upload it.
  spec.metadata["allowed_push_host"] = "https://not-published.invalid"
  spec.required_ruby_version = ">= 3.2"

  spec.files = Dir["lib/**/*.rb", "exe/*", "README.md", "LICENSE.txt"]
  spec.bindir = "exe"
  spec.executables = ["strong_jobs"]

  spec.add_dependency "prism", "~> 1.0"
end
