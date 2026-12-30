module StrongJobs
  # One thing that would go wrong.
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

        problems = queue_problems(jobs, old.signature, new.signature)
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
