require "open3"

module StrongJobs
  # Reads two versions of the app from git. It never checks anything out or changes files.
  class Repository
    # Folders we don't read, unless they're inside app, like app/jobs/features.
    SKIPPED = %r{\A(?:(?!app/)[^/]+/)*(?:spec|test|features|vendor|node_modules|tmp)/|(\A|/)db/(migrate|seeds)}
    DEFAULT_BASES = %w[origin/main origin/master main master].freeze

    attr_reader :base

    # head is a commit, or nil for the files as they are on disk right now.
    def initialize(directory, base: nil, head: nil)
      @directory = directory
      @directory = git("rev-parse", "--show-toplevel").chomp
      @head = commit(head) if head
      target = base ? commit(base) : default_base
      # Compare with where the branch started, so newer work on main isn't blamed on it.
      @base = git("merge-base", target, @head || "HEAD").chomp
      @parsed = {}
    end

    def before = @before ||= codebase(tree(@base))

    def after = @after ||= @head ? codebase(tree(@head)) : codebase(tree(@base).except(*changed), on_disk)

    private

    def codebase(blobs, files = [])
      missing = blobs.reject { |path, sha| @parsed.key?([path, sha]) }
      read(missing.values).zip(missing) { |source, key| @parsed[key] = SourceFile.new(key.first, source) }
      Codebase.new(blobs.map { |key| @parsed[key] } + files)
    end

    def on_disk
      changed.filter_map do |path|
        full_path = File.join(@directory, path)
        next unless File.file?(full_path)

        file = SourceFile.new(path, File.read(full_path, encoding: "UTF-8"))
        raise Error, "#{path} has a syntax error: #{file.errors.first}" if file.errors.any?
        file
      end
    end

    def changed
      @changed ||= (git("diff", "--name-only", "--no-renames", "--no-ext-diff", "-z", @base).split("\0") +
        git("ls-files", "--others", "--exclude-standard", "-z").split("\0")).uniq.select { |path| ruby?(path) }
    end

    # Path => blob id, for every Ruby file in a commit.
    def tree(ref)
      git("ls-tree", "-r", "-z", ref).split("\0").filter_map do |entry|
        details, path = entry.split("\t", 2)
        mode, _type, sha = details.split
        [path, sha] if mode.start_with?("100") && ruby?(path)
      end.to_h
    end

    def ruby?(path) = path.end_with?(".rb", ".rake") && !path.match?(SKIPPED)

    # Reads many files with one git command, which is much faster than one each.
    def read(shas)
      return [] if shas.empty?
      output, status = Open3.capture2("git", "-C", @directory, "cat-file", "--batch",
                                      stdin_data: shas.join("\n") + "\n", binmode: true)
      raise Error, "git couldn't read the files" unless status.success?

      position = 0
      shas.map do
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
      raise Error, "Couldn't find main or master. Say what to compare with: strong_jobs check --base BRANCH"
    end

    def commit(name)
      git("rev-parse", "--verify", "--quiet", "--end-of-options", "#{name}^{commit}").chomp
    rescue Error
      raise Error, "Couldn't find #{name} in this git repository"
    end

    def git(*arguments)
      output, error, status = Open3.capture3("git", "-C", @directory, *arguments)
      raise Error, error.empty? ? "git #{arguments.first} failed" : error.strip unless status.success?
      output.force_encoding("UTF-8")
    end
  end
end
