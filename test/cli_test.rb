require_relative "test_helper"

class CLITest < Minitest::Test
  include Helpers
  include TestRepository

  def setup
    super
    write "app/jobs/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
    write "app/models/user.rb", "ExportJob.perform_later(user)\n"
    commit
    git "checkout", "-q", "-b", "change"
  end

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

  # Schedule files

  def test_jobs_queued_by_solid_queue
    write "app/models/user.rb", "ExportJob.perform_now(user)\n"
    write "config/recurring.yml", "production:\n  export:\n    class: ExportJob\n    args: [1]\n    schedule: every hour\n"
    commit_to_main
    change_job "user, account"
    code, out, = run_cli("check")
    assert_equal 1, code
    assert_includes out, "queued at config/recurring.yml:3"
    refute_includes out, "may break"
  end

  def test_schedule_arguments
    { "args: [1, 2]" => 1, "args: 1" => 0, "args: [1, {format: csv}]" => 1, "args: [<%= 1 %>]" => 0, "args: [<%= 1 %>, 2]" => 1, "queue: low" => 0 }.each do |args, expected|
      change_job "user = nil, format = nil"
      commit_to_main
      write "config/schedule.yml", "export:\n  cron: '* * * * *'\n  class: ExportJob\n  #{args}\n"
      commit_to_main
      change_job "user = nil"
      write "app/models/user.rb", "ExportJob.perform_later(user)\n"
      assert_equal expected, run_cli("check").first, args
    end
  end

  def test_solid_queue_sends_a_last_hash_as_keywords
    change_job "user, format: nil"
    commit_to_main
    write "config/recurring.yml", "export:\n  class: ExportJob\n  args: [1, {format: csv}]\n"
    commit_to_main
    change_job "user"
    assert_includes run_cli("check")[1], "keep sending it"
    change_job "user, format: nil, size: nil"
    assert_equal 0, run_cli("check").first
  end

  def test_a_schedule_it_cannot_read
    write "config/recurring.yml", "a: [\n"
    code, _, err = run_cli("check")
    assert_equal 0, code
    assert_includes err, "Skipped config/recurring.yml"
  end

  # Files it can't use

  def test_a_template_anywhere_is_skipped
    ["class <%= name %>Job\nend\n", "class A\n  <% if x %>\n  b\n  <% end %>\nend\n", "class A\n  self.table = <%= t %>\n  def b(<%= c %>)\n  end\nend\n",
     "<%= header %>\nclass A\nend\n", "<% module_namespacing do -%>\nclass A < B\nend\n<% end -%>\n"].each do |source|
      write "lib/generators/x/files/j.rb", source
      code, _, err = run_cli("check")
      assert_equal 0, code, source
      assert_includes err, "Skipped lib/generators/x/files/j.rb"
    end
  end

  def test_a_template_this_branch_did_not_change_is_not_mentioned
    write "lib/generators/x/files/j.rb", "class <%= name %>Job\nend\n"
    commit_to_main
    assert_empty run_cli("check")[2]
  end

  def test_a_generator_template_is_skipped
    write "lib/generators/job/templates/job.rb", "class <%= class_name %>Job < ApplicationJob\nend\n"
    change_job "user, account"
    code, _, err = run_cli("check")
    assert_equal 1, code
    assert_includes err, "Skipped lib/generators/job/templates/job.rb"
  end

  def test_a_syntax_error_in_the_commit_being_checked
    write "app/jobs/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(user, \n"
    commit
    code, _, err = run_cli("check", "--head", "HEAD")
    assert_equal 2, code
    assert_includes err, "app/jobs/export_job.rb has a syntax error"
  end

  def test_an_old_syntax_error_does_not_stop_the_check
    write "app/models/broken.rb", "x = Foo::.bar\nclass Foo::.baz\n"
    commit_to_main
    change_job "user, account"
    assert_equal 1, run_cli("check").first
  end

  def test_arguments_that_are_not_valid_text
    File.binwrite File.join(@dir, "app/jobs/export_job.rb"), "class ExportJob < ApplicationJob\n  def perform(user, a = '\xFF', b = 1)\n  end\nend\n"
    code, _, err = run_cli("check")
    assert_equal 2, code
    assert_includes err, "app/jobs/export_job.rb has a syntax error"

    commit_to_main
    change_job "account, user"
    assert_equal 1, run_cli("check").first
  end

  def test_an_unexpected_error_is_not_reported_as_unsafe
    code, _, err = StrongJobs::Checker.stub(:new, ->(*) { raise NoMethodError, "oops" }) { run_cli("check") }
    assert_equal 2, code
    assert_includes err, "oops"
  end

  def test_git_is_not_installed
    path, ENV["PATH"] = ENV["PATH"], ""
    code, _, err = run_cli("check")
    assert_equal 2, code
    assert_includes err, "git isn't installed"
  ensure
    ENV["PATH"] = path
  end

  # Which files count

  def test_two_apps_with_the_same_job
    %w[admin shop].each do |app|
      write "apps/#{app}/config/application.rb", "\n"
      write "apps/#{app}/app/jobs/sync_job.rb", "class SyncJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
      write "apps/#{app}/app/models/user.rb", "SyncJob.perform_later(1)\n"
    end
    commit_to_main
    write "apps/admin/app/jobs/sync_job.rb", "class SyncJob < ApplicationJob\n  def perform(user, account)\n  end\nend\n"
    commit
    code, out, = run_cli("check", "--head", "HEAD")
    assert_equal 1, code
    assert_includes out, "queued at apps/admin/app/models/user.rb:1"
    refute_includes out, "apps/shop"
  end

  def test_a_job_shared_by_two_apps_is_reported_once
    %w[admin shop].each do |app|
      write "apps/#{app}/config/application.rb", "\n"
      write "apps/#{app}/app/models/user.rb", "ExportJob.perform_later(1)\n"
    end
    commit_to_main
    change_job "user, account"
    _, out, = run_cli("check")
    assert_includes out, "1 unsafe job change found."
    assert_equal 1, out.scan("given 1").size
    assert_includes out, "queued at apps/admin/app/models/user.rb:1"
    assert_includes out, "queued at apps/shop/app/models/user.rb:1"
  end

  def test_an_app_that_moved
    write "config/application.rb", "\n"
    commit_to_main
    FileUtils.mkdir_p File.join(@dir, "apps/core")
    %w[app config].each { |folder| FileUtils.mv File.join(@dir, folder), File.join(@dir, "apps/core") }
    write "apps/core/app/jobs/export_job.rb", "class ExportJob < ApplicationJob\n  def perform(user, account)\n  end\nend\n"
    assert_equal 1, run_cli("check").first
  end

  def test_folders_inside_app_are_not_skipped
    %w[features test vendor spec].each do |folder|
      write "app/jobs/#{folder}/sync_#{folder}_job.rb", "class Sync#{folder.capitalize}Job < ApplicationJob\n  def perform(user)\n  end\nend\n"
    end
    write "spec/dummy/app/jobs/dummy_job.rb", "class DummyJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
    commit_to_main
    Dir.glob("{app,spec}/**/*_job.rb", base: @dir).each { |path| write path, File.read(File.join(@dir, path)).sub("(user)", "(user, account)") }
    out = run_cli("check")[1]
    %w[Features Test Vendor Spec].each { |name| assert_includes out, "Sync#{name}Job" }
    refute_includes out, "DummyJob"
  end

  def test_jobs_queued_by_a_migration_this_branch_adds
    ["db/migrate/1_backfill.rb", "db/post_migrate/1_backfill.rb"].each do |path|
      write path, "ExportJob.perform_later(1, 2)\n"
      change_job "user, format = nil"
      code, out, = run_cli("check")
      assert_equal 1, code
      assert_includes out, "queued at #{path}:1"
      FileUtils.rm File.join(@dir, path)
    end
  end

  def test_old_migrations_do_not_count
    change_job "user, format = nil"
    %w[migrate post_migrate].each { |folder| write "db/#{folder}/1_backfill.rb", "ExportJob.perform_later(1, 2)\n" }
    commit_to_main
    change_job "user"
    write "app/models/user.rb", "ExportJob.perform_later(1)\n"
    assert_equal 0, run_cli("check").first

    write "db/migrate/1_backfill.rb", "# Edited later\nExportJob.perform_later(1, 2)\n"
    change_job "user, format = nil, size = nil"
    write "db/migrate/1_backfill.rb", "ExportJob.perform_later(1, 2, 3)\n"
    assert_equal 0, run_cli("check").first
    commit
    assert_equal 0, run_cli("check", "--head", "HEAD").first
  end

  def test_only_cucumber_folders_named_features_are_skipped
    job = ->(name, params) { "class #{name}Job < ApplicationJob\n  def perform(#{params})\n  end\nend\n" }
    paths = { "lib/features/a_job.rb" => "A", "packs/features/app/jobs/b_job.rb" => "B", "features/c_job.rb" => "C",
              "features/support/d_job.rb" => "D", "packs/x/features/step_definitions/e_job.rb" => "E" }
    paths.each { |path, name| write path, job.(name, "user") }
    commit_to_main
    paths.each { |path, name| write path, job.(name, "user, account") }
    assert_equal %w[AJob BJob CJob], run_cli("check")[1].scan(/^(\w+)  /).flatten.sort
  end

  def test_a_file_name_that_is_not_valid_text
    change_job "user"
    write "notes.txt", "hi"
    commit_to_main
    change_job "user, account"
    blob = IO.popen(["git", "-C", @dir, "hash-object", "notes.txt"], &:read).chomp
    # Not every computer can save a file with this name, so it only goes in git.
    names = ["caf\xE9.txt", "app/jobs/caf\xE9_job.rb"].map { |name| "100644 #{blob}\t#{name}\0".b }
    IO.popen(["git", "-C", @dir, "update-index", "-z", "--index-info"], "wb") { |io| io << names.join }
    assert_equal [1, ""], run_cli("check").values_at(0, 2)
    git "add", "app"
    IO.popen(["git", "-C", @dir, "update-index", "-z", "--index-info"], "wb") { |io| io << names.join }
    git "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "x"
    assert_equal [1, ""], run_cli("check", "--head", "HEAD").values_at(0, 2)
    assert_equal [0, ""], run_cli("check", "--base", "HEAD", "--head", "HEAD").values_at(0, 2)
  end

  def test_a_file_that_is_not_utf8
    source = ->(params) { "# encoding: ISO-8859-1\nclass ExportJob < ApplicationJob\n  def perform(#{params})\n  end\nend\n".encode("ISO-8859-1") }
    write "app/jobs/export_job.rb", source.("user, name = 'é'")
    write "app/jobs/other_job.rb", "class OtherJob < ApplicationJob\n  def perform(user, name = 'é')\n  end\nend\n"
    commit_to_main
    write "app/jobs/export_job.rb", source.("user, name = 'é', é:")
    write "app/jobs/other_job.rb", "class OtherJob < ApplicationJob\n  def perform(user, name = 'é', size:)\n  end\nend\n"
    code, out, err = run_cli("check")
    assert_equal [1, ""], [code, err]
    assert_includes out, "+ perform(user, name = 'é', é:)"
    assert_includes out, "accept `é` with"
  end

  def test_the_script_for_real_commits_tells_crashes_from_unsafe_changes
    change_job "user"
    commit
    shas = ["user, account", "user, account", "user, ("].map do |params|
      change_job params
      commit
      IO.popen(["git", "-C", @dir, "rev-parse", "HEAD"], &:read).chomp
    end
    list = File.join(@dir, "list.txt")
    File.write list, shas.map { |sha| "test/app #{sha}\n" }.join
    env = { "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "url.#{@dir}.insteadOf", "GIT_CONFIG_VALUE_0" => "https://github.com/test/app.git" }
    out, err, status = Open3.capture3(env, "sh", File.expand_path("../docs/check_real_commits.sh", __dir__), File.join(@dir, "out"), list)
    assert status.success?, err
    assert_equal "test/app #{shas[0]}\n", out
    assert_includes err, "Couldn't check test/app #{shas[2]}"
  end

  # Finding where to compare from

  def test_which_branch_it_compares_with
    change_job "user, account"
    commit
    git "branch", "-f", "master", "change"
    assert_equal 1, run_cli("check").first, "main comes before master"
    git "update-ref", "refs/remotes/origin/master", "change"
    assert_equal 0, run_cli("check").first, "origin/master comes before main"
    git "update-ref", "refs/remotes/origin/main", "main"
    assert_equal 1, run_cli("check").first, "origin/main comes first"
  end

  def test_no_main_or_master
    git "branch", "-m", "main", "trunk"
    code, _, err = run_cli("check")
    assert_equal 2, code
    assert_includes err, "Say what to compare with"
  end

  def test_a_shallow_clone
    write "README", "x"
    commit
    git "checkout", "-q", "main"
    write "NEWS", "x"
    commit
    Dir.mktmpdir do |copy|
      system("git", "clone", "-q", "--depth", "1", "--no-single-branch", "file://#{@dir}", copy, exception: true)
      [["--base", "origin/main", "--head", "origin/change"], ["--base", "missing"]].each do |options|
        err = StringIO.new
        assert_equal 2, StrongJobs::CLI.new(["check", *options], directory: copy, out: StringIO.new, err:).run
        assert_includes err.string, "fetch-depth: 0"
      end
    end
  end

  def test_branches_with_nothing_in_common
    git "checkout", "-q", "--orphan", "other"
    write "README", "x"
    commit
    _, _, err = run_cli("check")
    assert_includes err, "no history in common"
  end

  def test_ignoring_a_job_that_was_not_flagged
    change_job "user, account"
    code, _, err = run_cli("check", "--ignore", "ExprotJob")
    assert_equal 1, code
    assert_includes err, "--ignore ExprotJob didn't match"
    assert_empty run_cli("check", "--ignore", "ExportJob")[2]
  end

  def test_a_real_syntax_error_is_not_mistaken_for_a_template
    { "app/jobs/a_job.rb" => "x = '<%'\nclass", "app/views/templates/a.rb" => "class" }.each do |path, source|
      write path, source
      assert_equal 2, run_cli("check").first, path
      FileUtils.rm File.join(@dir, path)
    end
  end

  def test_a_file_deleted_in_the_commit_being_checked
    write "app/jobs/z.rb", "class ExportJob\n  def perform(user, account)\n  end\nend\n"
    write "app/models/user.rb", "ExportJob.perform_later(1, 2)\n"
    commit_to_main
    FileUtils.rm File.join(@dir, "app/jobs/z.rb")
    commit
    assert_equal 1, run_cli("check", "--head", "HEAD").first
  end

  def test_one_of_two_apps_moves
    %w[admin shop].each do |app|
      write "#{app}/config/application.rb", "\n"
      write "#{app}/app/jobs/#{app}_job.rb", "class #{app.capitalize}Job < ApplicationJob\n  def perform(user)\n  end\nend\n"
    end
    commit_to_main
    FileUtils.mv File.join(@dir, "shop"), File.join(@dir, "store")
    write "store/app/jobs/shop_job.rb", "class ShopJob < ApplicationJob\n  def perform(user, account)\n  end\nend\n"
    assert_includes run_cli("check")[1], "ShopJob"
  end

  def test_an_app_inside_another_app
    ["", "admin/"].each do |app|
      write "#{app}config/application.rb", "\n"
      write "#{app}app/jobs/sync_job.rb", "class SyncJob < ApplicationJob\n  def perform(user)\n  end\nend\n"
      write "#{app}app/models/user.rb", "SyncJob.perform_later(1)\n"
    end
    commit_to_main
    write "admin/app/jobs/sync_job.rb", "class SyncJob < ApplicationJob\n  def perform(user, account)\n  end\nend\n"
    out = run_cli("check")[1]
    assert_equal ["admin/app/models/user.rb:1"], out.scan(/queued at (\S+)/).flatten
    assert_includes out, "1 unsafe job change found."
  end

  def test_schedule_arguments_with_a_shared_key
    ["{*k : 1}", "{<<: *shared}", "{[1]: 2}"].each do |hash|
      yaml = "k: &k format\ns: &shared {size: 1}\na: {class: ExportJob, args: [1, #{hash}]}\n"
      arguments = StrongJobs::ScheduleFile.new("config/recurring.yml", yaml).calls.first.arguments
      assert_equal [1, [], true], [arguments.count, arguments.keywords, arguments.dynamic], hash
    end
  end

  def test_reading_schedules
    read = ->(yaml, file: "schedule") { StrongJobs::ScheduleFile.new("config/#{file}.yml", yaml).calls.first }
    assert_equal 5, read.("<%# a\nb %>\n<% if x\n%>\na: {class: ExportJob}\n").line
    assert_equal [1, []], read.("a: {class: ExportJob, args: [{b: 1}]}").arguments.then { |a| [a.count, a.keywords] }
    assert_equal [0, [:b]], read.("a: {class: ExportJob, args: [{b: 1}]}", file: "recurring").arguments.then { |a| [a.count, a.keywords] }
    assert_equal [0, 0, 1], ["", "null", "''"].map { |args| read.("a:\n  class: ExportJob\n  args: #{args}\n").arguments.count }
    unclear = ["args: '[1, 2]'", "args: <%= list %>", "date_as_argument: true", "<<: *shared"]
    unclear.each { |line| assert read.("x: &shared {y: 1}\na:\n  class: ExportJob\n  #{line}\n").arguments.dynamic, line }
    refute read.("a: {class: ExportJob, args: [1]}").arguments.dynamic
  end
end
