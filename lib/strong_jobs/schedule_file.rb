require "psych"

module StrongJobs
  # Reads the jobs a schedule queues: config/recurring.yml for Solid Queue, config/schedule.yml for sidekiq-cron.
  # Works like SourceFile, but only ever finds calls.
  class ScheduleFile
    attr_reader :path, :calls, :errors

    def initialize(path, source)
      @path = path
      @solid_queue = File.basename(path).start_with?("recurring")
      @calls, @errors = [], []

      # We can't run ERB, so each tag becomes a plain word. Newlines are kept so line numbers stay right.
      yaml = source.scrub.gsub(/<%(=?).*?%>/m) { |tag| ($1.empty? ? "" : "ERB") + "\n" * tag.count("\n") }
      (Psych.parse(yaml) || []).grep(Psych::Nodes::Mapping).each { |task| read(task) }
    rescue Psych::SyntaxError => e
      @errors << e.message
    end

    def definitions = []
    def references = []

    private

    def read(task)
      options = task.children.each_slice(2).to_h { |key, value| [key.respond_to?(:value) && key.value, value] }
      name = options["class"]
      return unless name.is_a?(Psych::Nodes::Scalar)

      arguments = arguments_from(options["args"])
      # A shared default or an added date can change what's sent.
      arguments = arguments.with(dynamic: true) if options.key?("<<") || options.key?("date_as_argument")
      @calls << Call.new(constant: "::#{name.value.delete_prefix("::")}", nesting: [], name: :perform_later, arguments:,
                         runs_now: nil, path: @path, line: name.start_line + 1)
    end

    def arguments_from(node)
      # Only counts the arguments we're sure of.
      count, keywords, dynamic = 0, [], false
      case node
      when nil then nil
      when Psych::Nodes::Sequence
        *values, last = node.children
        # Solid Queue sends a last hash as keywords. sidekiq-cron sends it as one value.
        if @solid_queue && last.is_a?(Psych::Nodes::Mapping)
          names = last.children.each_slice(2).map { |key, _| key.value if key.is_a?(Psych::Nodes::Scalar) && key.value != "<<" }
          # A name shared from somewhere else in the file, like `*key`, isn't one we can read here.
          dynamic = names.include?(nil)
          keywords = names.compact.map { |key| key.delete_prefix(":").to_sym }
        else
          values = node.children
        end
        count = values.size
      when Psych::Nodes::Scalar
        # sidekiq-cron also accepts a list written as JSON text.
        dynamic = node.value.match?(/ERB|\A\[/)
        count = 1 unless dynamic || !node.quoted && ["", "~", "null"].include?(node.value)
      else
        dynamic = @solid_queue || node.is_a?(Psych::Nodes::Alias)
        count = 1 unless dynamic
      end
      Arguments.new(count:, keywords:, dynamic:)
    end
  end
end
