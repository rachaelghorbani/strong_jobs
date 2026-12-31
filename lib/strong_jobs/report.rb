module StrongJobs
  # Turns findings into text for the terminal.
  class Report
    def initialize(findings) = @findings = findings

    def to_s
      return "No unsafe job argument changes found." if @findings.empty?

      count = "#{@findings.size} unsafe job change#{"s" if @findings.size > 1} found."
      [*@findings.map { |f| describe(f) }, count].join("\n\n")
    end

    private

    def describe(finding)
      hint, steps = advice(finding)
      [
        "#{finding.job}  #{finding.after.path}:#{finding.after.line}",
        "  - #{finding.before.signature.source}\n  + #{finding.after.signature.source}",
        *finding.problems.group_by(&:where).map { |where, problems| explain(where, problems) },
        "  Safe way:#{hint}\n" + steps.each_with_index.map { |step, i| "    #{i + 1}. #{step}" }.join("\n")
      ].join("\n\n")
    end

    def explain(where, problems)
      verb = problems.flat_map(&:calls).any? { |c| !c.arguments.dynamic } ? "will" : "may"
      title = if where == :queue
        "Jobs already in the queue #{verb} break when the new code runs them:"
      else
        "Servers still running the old code #{verb} break on jobs the new code sends:"
      end
      lines = problems.flat_map do |p|
        ["    #{p.error}", *p.calls.map { |c| "      #{c.runs_now ? "retried after perform_now" : "queued"} at #{c.path}:#{c.line}" }]
      end
      ["  #{title}", *lines].join("\n")
    end

    NEW_JOB = ["In this deploy, add a new job class with the new arguments, and leave this one as it was. Don't queue it yet.",
               "In the next deploy, queue the new job instead of this one.",
               "Once the old jobs have run, delete this one."].freeze

    # A short hint, or nil, and the steps to follow.
    def advice(finding)
      old, new, problems = finding.before.signature, finding.after.signature, finding.problems

      if (names = old.switched(new)).any?
        [" One method can't take #{list(names)} both ways. Use a different name for the new one, or a new job class:", NEW_JOB]
      elsif old.moves?(new) || problems.any? { |p| p.kind == :reordered }
        [" Keep the existing arguments in the same order, and add new ones at the end. If you can't, use a new job class:", NEW_JOB]
      elsif problems.any? { |p| unnamed?(p) || ((old.shifts? || new.shifts?) && p.kind.end_with?("_arguments")) }
        [nil, NEW_JOB]
      else
        [rename_hint(old.renamed(new)), two_deploys(problems)]
      end
    end

    # We can't tell a new name for the same value from a different value, and the steps only work for a new name.
    def rename_hint(pairs)
      return if pairs.empty?
      before, after = pairs.transpose
      one = pairs.one?
      " If #{list(after)} #{one ? "holds a different value" : "hold different values"} than #{list(before)} did, use a new job class. " \
        "If #{one ? "it's just a new name" : "they're just new names"}, follow these steps:"
    end

    # Without a name, there's nothing to give a default value to, as with perform(user, (a, b)).
    def unnamed?(problem)
      names = problem.missing + problem.extra
      names.empty? || names.include?(nil)
    end

    def two_deploys(problems)
      queue, old_server = problems.partition { |p| p.where == :queue }
      added = queue.flat_map(&:missing) | old_server.flat_map(&:extra)
      removed = queue.flat_map(&:extra) | old_server.flat_map(&:missing)

      first, second = [], []
      if added.any?
        first << "let perform accept #{list(added)} with a default value, but don't send #{it(added)} yet"
        second << "start sending #{it(added)}"
      end
      if removed.any?
        first << "give #{list(removed)} a default value, and keep sending #{it(removed)}"
        second << "stop sending #{removed.one? && added.empty? ? "it" : list(removed)}"
        last = "Once the old jobs have run, remove #{list(removed)} from perform."
      end
      ["In this deploy, #{first.join(". Also ")}.", "In the next deploy, #{second.join(" and ")}.", *last]
    end

    def list(names) = names.map { |n| "`#{n}`" }.join(" and ")
    def it(names) = names.one? ? "it" : "them"
  end
end
