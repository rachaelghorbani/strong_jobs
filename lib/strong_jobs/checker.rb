module StrongJobs
  # One thing that would go wrong. `where` is :queue (old job, new code) or :old_server (new job, old code).
  Problem = Data.define(:where, :kind, :missing, :extra, :error, :call)

  Finding = Data.define(:job, :before, :after, :problems)

  # Compares two versions of the app.
  class Checker
    def initialize(before, after)
      @before = before
      @after = after
    end

    def findings
      changed_jobs.filter_map do |(old, new), jobs|
        next if jobs.all? { |job| @before.only_runs_now?(job) && @after.only_runs_now?(job) }

        problems = queue_problems(jobs, old.signature, new.signature) +
          old_server_problems(jobs, old.signature, new.signature)
        next if problems.empty?

        Finding.new(job: jobs.include?(new.owner) ? new.owner : jobs.first, before: old, after: new,
                    problems: problems.uniq { |p| [p.where, p.kind, p.missing, p.extra] })
      end
    end

    private

    # Jobs that share a perform method, such as a parent and its children, are checked together.
    def changed_jobs
      (@before.jobs & @after.jobs).filter_map do |job|
        old, new = @before.perform_method(job), @after.perform_method(job)
        [[old, new], job] if old && new && old.signature != new.signature
      end.group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    end

    # Jobs queued before the deploy, run by the new code.
    def queue_problems(jobs, old, new)
      calls = jobs.flat_map { |job| @before.queued_calls(job) }
      known = calls.reject { |c| c.arguments.dynamic }.select { |c| old.problem_with(c.arguments).nil? }
      problems = known.filter_map { |c| problem(:queue, new, old, c.arguments, c) }

      # If we can't see every call, fall back to what the old method would have accepted.
      if known.empty? || calls.any? { |c| c.arguments.dynamic } || jobs.any? { |job| @before.passed_around?(job) }
        limit = new.positional.size + 1
        problems += old.possible_arguments(limit).filter_map { |a| problem(:queue, new, old, a, nil) }
      end
      problems
    end

    # Jobs queued by the new code, run by a server that hasn't been updated yet.
    # Accepting a new argument is safe until something sends it, so this only looks at calls.
    def old_server_problems(jobs, old, new)
      unclear, known = jobs.flat_map { |job| @after.queued_calls(job) }.partition { |c| c.arguments.dynamic }
      problems = known.reject { |c| new.problem_with(c.arguments) }
                      .filter_map { |c| problem(:old_server, old, new, c.arguments, c) }

      # A call that has just started using *args or **options may be sending the new arguments.
      if unclear.any? && jobs.none? { |job| @before.queued_calls(job).any? { |c| c.arguments.dynamic } }
        problems += new.possible_arguments(old.positional.size + 1)
                       .filter_map { |a| problem(:old_server, old, new, a, unclear.first) }
      end
      problems
    end

    # Would `receiver` run arguments that were written for `sender`?
    def problem(where, receiver, sender, arguments, call)
      kind, error = receiver.problem_with(arguments)
      kind ||= :reordered if sender.reordered_by?(receiver, arguments.count)
      return unless kind

      Problem.new(where:, kind:, error:, call:, missing: receiver.missing_from(arguments),
                  extra: receiver.not_taken_from(arguments, sender))
    end
  end
end
