module StrongJobs
  # Every class, method and call in one version of the app.
  class Codebase
    SIDEKIQ = %w[Sidekiq::Job Sidekiq::Worker].freeze

    def initialize(files)
      @files = files
      @definitions = files.flat_map(&:definitions).group_by(&:name)
    end

    def classes = @definitions.keys

    def jobs = @jobs ||= classes.select { |name| sidekiq?(name) || job?(name) }

    # True if the job is written for Sidekiq directly, without Active Job.
    def sidekiq?(name) = inherits?(name) { |d| d.includes.any? { |mod| SIDEKIQ.include?(resolve(mod, d.nesting)) } }

    # The perform method a job runs, which may come from a parent class or a module.
    # Returns nil if there isn't one, or if part of the class is somewhere we can't see.
    def perform_method(name, seen = [])
      return if seen.include?(name) || !(parts = @definitions[name])
      seen << name

      perform_from(parts, :prepends, seen) || parts.filter_map { |d| d.methods[:perform] }.last ||
        perform_from(parts, :includes, seen) || perform_method(parent_of(name), seen)
    end

    # The class at the top of the family tree, if it's one we can't see, such as a class from a gem.
    def unseen_parent(name, seen = [])
      return if seen.include?(name)
      parent = parent_of(name)
      @definitions.key?(parent) ? unseen_parent(parent, seen + [name]) : parent
    end

    # Calls that put this job in the queue. If the job is retried, a perform_now that fails does too.
    def queued_calls(name)
      # Sidekiq jobs only have a perform_later in schedules, where ScheduleFile uses it for both kinds.
      ways = sidekiq?(name) ? [:perform_later, *SourceFile::SIDEKIQ_QUEUES] : %i[perform_later perform_now new]
      calls_to(name).select do |c|
        ways.include?(c.name) && (!c.runs_now || (c.runs_now == :perform_now && retried?(name)))
      end
    end

    # True if the job is only ever run on the spot, so it never waits in the queue.
    def only_runs_now?(name)
      calls_to(name).any?(&:runs_now) && queued_calls(name).empty? && !passed_around?(name)
    end

    # True if the class or its name is used as a value, so it may be queued somewhere we can't follow.
    def passed_around?(name)
      @references ||= @files.flat_map(&:references).map { |r| resolve(r.constant, r.nesting) }.to_set
      @references.include?(name)
    end

    private

    # True if the job uses retry_on or retry_job.
    def retried?(name) = inherits?(name) { |d| d.retries.any? }

    # True if the block is true for the class, a parent class or a module.
    def inherits?(name, seen = [], &check)
      return false if seen.include?(name) || !(parts = @definitions[name])
      seen << name

      parts.any? { |d| check.(d) || (d.prepends + d.includes).any? { |mod| inherits?(resolve(mod, [d.name, *d.nesting]), seen, &check) } } ||
        inherits?(parent_of(name), seen, &check)
    end

    def perform_from(parts, kind, seen)
      parts.each do |definition|
        definition.public_send(kind).each do |mod|
          found = perform_method(resolve(mod, [definition.name, *definition.nesting]), seen)
          return found if found
        end
      end
      nil
    end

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
