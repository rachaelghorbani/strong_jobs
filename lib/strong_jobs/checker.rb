module StrongJobs
  # One thing that would go wrong, and the calls that cause it.
  # `where` is :queue (old job, new code) or :old_server (new job, old code).
  Problem = Data.define(:where, :kind, :missing, :extra, :error, :calls)

  Finding = Data.define(:job, :before, :after, :problems)

  # Compares two versions of an app.
  class Checker
    # Puts the calls behind the same problem together.
    def self.combine(problems)
      problems.group_by { |p| p.with(calls: []) }.map do |problem, same|
        problem.with(calls: same.flat_map(&:calls).uniq { |c| [c.path, c.line] })
      end
    end

    # A job shared by several apps in one repo is found once for each app.
    def self.merge(findings)
      findings.group_by { |f| f.with(problems: []) }.map do |finding, same|
        finding.with(problems: combine(same.flat_map(&:problems)))
      end
    end

    def initialize(before, after)
      @before = before
      @after = after
    end

    def findings
      # Jobs that share a perform method, such as a parent and its children, are checked together.
      # Sidekiq jobs are kept apart from Active Jobs, since they send keywords differently.
      groups = changed(@before.jobs & @after.jobs).group_by { |name, change| [*change, @before.sidekiq?(name)] }
      groups.filter_map do |(old, new, sidekiq), pairs|
        jobs = pairs.map(&:first)
        signatures = [old.signature, new.signature]
        # Sidekiq never sends keywords, so an optional one can't be in the queue.
        signatures.map! { |s| s.with(optional_keywords: [], keyword_rest: false) } if sidekiq
        problems = queue_problems(jobs, *signatures) + old_server_problems(jobs, *signatures)
        next if problems.empty?

        Finding.new(job: jobs.include?(new.owner) ? new.owner : jobs.first, before: old, after: new,
                    problems: Checker.combine(problems))
      end
    end

    def warnings
      changed((@before.classes & @after.classes) - (@before.jobs & @after.jobs)).filter_map do |name, _|
        next unless (parent = @after.unseen_parent(name))
        "Skipped #{name}: its parent class #{parent} isn't in this repo, so strong_jobs can't tell if it's a job."
      end
    end

    private

    # [name, [old perform, new perform]] for each class whose perform takes different arguments now.
    def changed(names)
      names.map { |name| [name, [@before.perform_method(name), @after.perform_method(name)]] }
           .select { |_, (old, new)| old && new && old.signature != new.signature }
    end

    # Jobs queued before the deploy, run by the new code.
    def queue_problems(jobs, old, new)
      return [] if jobs.all? { |job| @before.only_runs_now?(job) }

      calls = jobs.flat_map { |job| @before.queued_calls(job) }
      unclear, clear = calls.partition { |c| c.arguments.dynamic }
      known = clear.select { |c| old.problem_with(c.arguments).nil? }
      problems = known.filter_map { |c| problem(:queue, new, old, c.arguments, [c]) }

      # If we can't see every call, fall back to what the old method would have accepted.
      if known.empty? || unclear.any? || jobs.any? { |job| @before.passed_around?(job) }
        limit = new.positional.size + 1
        problems += old.possible_arguments(limit, unclear).filter_map { |a| problem(:queue, new, old, a, []) }
      end
      problems
    end

    # Jobs queued by the new code, run by a server that hasn't been updated yet.
    # Accepting a new argument is safe until something sends it, so this only looks at calls.
    def old_server_problems(jobs, old, new)
      calls = jobs.flat_map { |job| @after.queued_calls(job) }.reject { |c| new.problem_with(new.benefit_of_doubt(c.arguments)) }
      found = calls.to_h { |c| [c, problem(:old_server, old, new, old.benefit_of_doubt(c.arguments), [c])] }
      problems = found.values.compact
      unclear = calls.select { |c| c.arguments.dynamic && !found[c] }

      # A call that has just started using *args or **options may be sending the new arguments.
      if unclear.any? && jobs.none? { |job| @before.queued_calls(job).any? { |c| c.arguments.dynamic } }
        problems += new.possible_arguments(old.positional.size + 1, unclear)
                       .filter_map { |a| problem(:old_server, old, new, a, unclear) }
      end
      problems
    end

    # Would `receiver` run arguments that were written for `sender`?
    def problem(where, receiver, sender, arguments, calls)
      kind, error = receiver.problem_with(arguments) || wrong_values(receiver, sender, arguments)
      return unless kind

      Problem.new(where:, kind:, error:, calls:, missing: receiver.missing_from(arguments),
                  extra: receiver.not_taken_from(arguments, sender))
    end

    # Changes that don't raise an error, but give perform the wrong values.
    def wrong_values(receiver, sender, arguments)
      hashed = receiver.takes_keywords? || !sender.takes_keywords? ? [] : arguments.keywords.compact & receiver.positional
      if hashed.any?
        [:hashed, "No error, but `#{hashed.first}` would be a hash with the value inside it"]
      elsif !arguments.dynamic && (name, landed = sender.misplaced(receiver, arguments))
        order = "the arguments are in a different order, so values land in the wrong place"
        moved = "the value for `#{name}` would land in `#{landed}`" if name && landed && sender.switched(receiver).any?
        [:reordered, "No error, but #{moved || order}"]
      end
    end
  end
end
