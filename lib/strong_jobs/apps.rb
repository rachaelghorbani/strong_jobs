module StrongJobs
  # Parses both versions of a repo, and splits them into the Rails apps inside it.
  class Apps
    APP = %r{(\A|/)\Kconfig/application\.rb\z}

    attr_reader :warnings

    def initialize(repository)
      @warnings = []
      changes = repository.changes
      @before = parse(repository.before)
      @after = @before.except(*changes.keys).merge(parse(changes.compact, changed: true))
    end

    # The old and new version of each app. Most repos have just one.
    def pairs
      old_roots, new_roots = roots(@before), roots(@after)
      pairs = (old_roots & new_roots).map { |root| [root, root] }
      gone, added = old_roots - new_roots, new_roots - old_roots
      pairs << [gone.first, added.first] if gone.one? && added.one?
      pairs = [[nil, nil]] if pairs.empty?
      pairs.map { |old, new| [app(@before, old, old_roots), app(@after, new, new_roots)] }
    end

    private

    def roots(files) = files.keys.grep(APP).map { |path| path.sub(APP, "") }

    # The files in one app, plus any that aren't in an app, since those may be shared.
    def app(files, root, roots)
      Codebase.new(files.filter_map do |path, file|
        home = roots.select { |r| path.start_with?(r) }.max_by(&:size)
        file if root.nil? || home.nil? || home == root
      end)
    end

    # Path => parsed file. Leaves out the ones it can't use.
    def parse(sources, changed: false)
      files = sources.to_h do |path, source|
        [path, path.match?(Repository::SCHEDULE) ? read_schedule(path, source) : read_ruby(path, source, changed)]
      end
      files.compact
    end

    def read_schedule(path, source)
      file = ScheduleFile.new(path, source)
      skip(path, file.errors.first) if file.errors.any?
      file
    end

    def read_ruby(path, source, changed)
      file = SourceFile.new(path, source)
      if template?(file, source)
        skip(path, "it looks like a template") if changed
        return
      end
      raise Error, "#{path} has a syntax error: #{file.errors.first}" if changed && file.errors.any?
      file
    end

    # Ruby can't read ERB tags, so a template has a syntax error on a line with a tag.
    def template?(file, source)
      lines = source.lines
      file.error_lines.any? { |number| lines[number - 1]&.include?("<%") }
    end

    def skip(path, reason) = @warnings |= ["Skipped #{path}: #{reason}"]
  end
end
