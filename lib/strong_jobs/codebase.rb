module StrongJobs
  # Every class, method and call in one version of the app.
  class Codebase
    def initialize(files)
      @files = files
      @definitions = files.flat_map(&:definitions).group_by(&:name)
    end

    def jobs = @jobs ||= @definitions.keys.select { |name| job?(name) }

    # The perform method a job runs, which may come from a parent class or a module.
    # Returns nil if there isn't one, or if part of the class is somewhere we can't see.
    def perform_method(name, seen = [])
      return if seen.include?(name) || !(parts = @definitions[name])
      seen += [name]

      own = parts.filter_map { |d| d.methods[:perform] }.last
      return own if own

      parts.each do |definition|
        definition.includes.each do |mod|
          found = perform_method(resolve(mod, [name, *definition.nesting]), seen)
          return found if found
        end
      end
      parent = parent_of(name)
      perform_method(parent, seen) if parent
    end

    # Calls that put this job in the queue.
    def queued_calls(name)
      calls_to(name).select { |c| !c.runs_now && %i[perform_later new].include?(c.name) }
    end

    # True if the job is only ever run on the spot, so it never waits in the queue.
    def only_runs_now?(name)
      calls_to(name).any?(&:runs_now) && queued_calls(name).empty? && !passed_around?(name)
    end

    # True if the class is used as a value, so it may be queued somewhere we can't follow.
    def passed_around?(name)
      @references ||= @files.flat_map(&:references).map { |r| resolve(r.constant, r.nesting) }.to_set
      @references.include?(name)
    end

    private

    def calls_to(name)
      @calls ||= @files.flat_map(&:calls).group_by { |c| resolve(c.constant, c.nesting) }
      @calls.fetch(name, [])
    end

    def job?(name, seen = [])
      return true if name == "ActiveJob::Base"
      return false if name.nil? || seen.include?(name)
      # Some apps have an ApplicationJob that isn't an Active Job, so only assume it is if we can't see it.
      return true if name == "ApplicationJob" && !@definitions.key?(name)
      job?(parent_of(name), seen + [name])
    end

    def parent_of(name)
      definition = @definitions.fetch(name, []).find(&:superclass)
      resolve(definition.superclass, definition.nesting) if definition
    end

    # Finds the class a name means, looking from the inside out as Ruby does.
    def resolve(constant, nesting)
      return constant.delete_prefix("::") if constant.start_with?("::")
      nesting.map { |outer| "#{outer}::#{constant}" }.find { |full| @definitions.key?(full) } || constant
    end
  end
end
