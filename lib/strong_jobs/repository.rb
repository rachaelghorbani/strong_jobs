require "open3"

module StrongJobs
  # Reads two versions of the app from git. It never checks anything out or changes files.
  class Repository
    # Folders we don't read, unless they're inside app, like app/jobs/test. The two in features are Cucumber's.
    SKIPPED = %r{\A(?:(?!app/)[^/]+/)*(?:spec|test|features/(?:step_definitions|support)|vendor|node_modules|tmp)/|(\A|/)db/seeds}
    MIGRATION = %r{(\A|/)db/(\w+_)?migrate/}
    SCHEDULE = %r{(\A|/)config/(recurring|schedule)\.ya?ml\z}
    APP = %r{(\A|/)\Kconfig/application\.rb\z}
    DEFAULT_BASES = %w[origin/main origin/master main master].freeze

    attr_reader :warnings

    # head is a commit, or nil for the files as they are on disk right now.
    def initialize(directory, base: nil, head: nil)
      @directory = directory
      @directory = git("rev-parse", "--show-toplevel").chomp
      @warnings = []
      @head = commit(head) if head
      # Compare with where the branch started, so newer work on main isn't blamed on it.
      @base = branch_point(base ? commit(base) : default_base)
    end

    # The old and new version of each app in the repo. Most repos have just one.
    def apps
      old_roots, new_roots = roots(before), roots(after)
      pairs = (old_roots & new_roots).map { |root| [root, root] }
      gone, added = old_roots - new_roots, new_roots - old_roots
      pairs << [gone.first, added.first] if gone.one? && added.one?
      pairs = [[nil, nil]] if pairs.empty?
      pairs.map { |old, new| [app(before, old, old_roots), app(after, new, new_roots)] }
    end

    private

    # Migrations only run once, so most jobs that old ones queued ran long ago. Only new ones count.
    def before = @before ||= parse(contents(old_tree.reject { |path, _| path.match?(MIGRATION) }))

    def after
      @after ||= begin
        current = changes.reject { |path, _| path.match?(MIGRATION) && old_tree.key?(path) }
        before.except(*current.keys).merge(parse(current.compact, changed: true))
      end
    end

    def old_tree = @old_tree ||= tree(@base)

    def roots(files) = files.keys.grep(APP).map { |path| path.sub(APP, "") }

    # The files in one app, plus any that aren't in an app, since those may be shared.
    def app(files, root, roots)
      Codebase.new(files.filter_map do |path, file|
        home = roots.select { |r| path.start_with?(r) }.max_by(&:size)
        file if root.nil? || home.nil? || home == root
      end)
    end

    def parse(sources, changed: false)
      sources.filter_map do |path, source|
        next [path, ScheduleFile.new(path, source)].tap { |_, file| skip(path, file.errors.first) if file.errors.any? } if path.match?(SCHEDULE)

        file = SourceFile.new(path, source)
        if template?(file, source)
          skip(path, "it looks like a template") if changed
          next
        end
        raise Error, "#{path} has a syntax error: #{file.errors.first}" if changed && file.errors.any?
        [path, file]
      end.to_h
    end

    # Ruby can't read ERB tags, so a template has a syntax error on a line with a tag.
    def template?(file, source)
      lines = source.lines
      file.error_lines.any? { |number| lines[number - 1]&.include?("<%") }
    end

    def skip(path, reason) = @warnings |= ["Skipped #{path}: #{reason}"]

    # Path => new contents, or nil if the file was deleted.
    def changes
      @changes ||= if @head
        new = tree(@head)
        (old_tree.keys - new.keys).to_h { |path| [path, nil] }.merge(contents(new.reject { |path, sha| old_tree[path] == sha }))
      else
        paths = git("diff", "--name-only", "--no-renames", "--no-ext-diff", "-z", @base).split("\0") |
          git("ls-files", "--others", "--exclude-standard", "-z").split("\0")
        paths.select { |path| read?(path) }.to_h do |path|
          full_path = File.join(@directory, path)
          [path, (File.read(full_path, encoding: "UTF-8") if File.file?(full_path))]
        end
      end
    end

    # Path => blob id, for every file we read in a commit.
    def tree(ref)
      git("ls-tree", "-r", "-z", ref).split("\0").filter_map do |entry|
        details, path = entry.split("\t", 2)
        mode, _type, sha = details.split
        [path, sha] if mode.start_with?("100") && read?(path)
      end.to_h
    end

    def read?(path) = path.end_with?(".rb", ".rake") && !path.match?(SKIPPED) || path.match?(SCHEDULE)

    # Reads many files with one git command, which is much faster than one each.
    def contents(blobs)
      return {} if blobs.empty?
      output, status = Open3.capture2("git", "-C", @directory, "cat-file", "--batch",
                                      stdin_data: blobs.values.join("\n") + "\n", binmode: true)
      raise Error, "git couldn't read the files" unless status.success?

      position = 0
      blobs.transform_values do
        line_end = output.index("\n", position)
        size = output[position...line_end].split.last.to_i
        source = output[line_end + 1, size]
        position = line_end + 1 + size + 1
        source.force_encoding("UTF-8")
      end
    end

    def default_base
      DEFAULT_BASES.each do |name|
        return commit(name)
      rescue Error
        next
      end
      raise Error, "Couldn't find main or master. Say what to compare with: strong_jobs check --base BRANCH#{shallow_hint}"
    end

    def branch_point(target)
      git("merge-base", target, @head || "HEAD").chomp
    rescue Error
      raise Error, "Couldn't find where this branch started: it has no history in common with what it's compared with#{shallow_hint}"
    end

    def shallow_hint
      return unless git("rev-parse", "--is-shallow-repository").chomp == "true"
      "\nThis is a shallow clone, so some history is missing. Run git fetch --unshallow, or in GitHub Actions " \
        "add fetch-depth: 0 to actions/checkout."
    end

    def commit(name)
      git("rev-parse", "--verify", "--quiet", "--end-of-options", "#{name}^{commit}").chomp
    rescue Error
      raise Error, "Couldn't find #{name} in this git repository#{shallow_hint}"
    end

    def git(*arguments)
      output, error, status = Open3.capture3("git", "-C", @directory, *arguments)
      raise Error, error.empty? ? "git #{arguments.first} failed" : error.strip unless status.success?
      output.force_encoding("UTF-8")
    rescue Errno::ENOENT
      raise Error, "strong_jobs needs git, but git isn't installed"
    end
  end
end
