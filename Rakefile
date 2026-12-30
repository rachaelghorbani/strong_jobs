require "bundler/gem_helper"
require "minitest/test_task"

Minitest::TestTask.create

# Only the local tasks. "rake release" would try to publish the gem.
desc "Install strong_jobs on this computer"
task "install:local" do
  Bundler::GemHelper.new(__dir__).install_gem(nil, true)
end

task default: :test
