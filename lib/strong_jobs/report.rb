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
      [
        "#{finding.job}  #{finding.after.path}:#{finding.after.line}",
        "  - #{finding.before.signature.source}\n  + #{finding.after.signature.source}",
        *finding.problems.group_by(&:where).map { |where, problems| explain(where, problems) },
        "  Safe way:\n" + steps(finding).each_with_index.map { |step, i| "    #{i + 1}. #{step}" }.join("\n")
      ].join("\n\n")
    end

    def explain(where, problems)
      verb = problems.any? { |p| p.call && !p.call.arguments.dynamic } ? "will" : "may"
      title = if where == :queue
        "Jobs already in the queue #{verb} break when the new code runs them:"
      else
        "Servers still running the old code #{verb} break on jobs the new code sends:"
      end
      lines = problems.flat_map do |p|
        ["    #{p.error || "The arguments are in a different order, so values land in the wrong place"}",
         ("      queued at #{p.call.path}:#{p.call.line}" if p.call)]
      end
      ["  #{title}", *lines.compact].join("\n")
    end

    def steps(finding)
      problems = finding.problems
      if problems.any? { |p| p.kind == :reordered }
        return ["Keep the existing arguments in the same order, and add new ones at the end.",
                "If the order has to change, make a new job class and switch to it."]
      end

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
