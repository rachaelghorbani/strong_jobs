require "optparse"

module StrongJobs
  # Exit codes: 0 is fine, 1 is unsafe changes found, 2 is the check couldn't run.
  class CLI
    def initialize(arguments, directory: Dir.pwd, out: $stdout, err: $stderr)
      @arguments = arguments.dup
      @directory = directory
      @out = out
      @err = err
      @options = {}
      @ignored = []
    end

    def run
      parser.parse!(@arguments)
      return 0 if @done
      raise Error, parser.help unless @arguments == ["check"]

      repository = Repository.new(@directory, **@options)
      checkers = repository.apps.map { |before, after| Checker.new(before, after) }
      ignored, findings = Checker.merge(checkers.flat_map(&:findings)).partition { |f| @ignored.include?(f.job) }

      warnings = repository.warnings | checkers.flat_map(&:warnings)
      unused = @ignored - ignored.map(&:job)
      warnings += unused.map { |job| "--ignore #{job} didn't match any unsafe change" }
      warnings.each { |warning| @err.puts "Warning: #{warning}" }
      @out.puts Report.new(findings)
      findings.empty? ? 0 : 1
    rescue Error, OptionParser::ParseError => e
      @err.puts e.message
      2
    rescue StandardError, SystemStackError => e
      @err.puts "strong_jobs crashed. This is a bug in strong_jobs, not in your app.", e.full_message(highlight: false)
      2
    end

    private

    def parser
      @parser ||= OptionParser.new do |o|
        o.banner = "Usage: strong_jobs check [options]"
        o.on("--base REF", "Branch or commit to compare with (default: main or master)") { |v| @options[:base] = v }
        o.on("--head REF", "Commit to check (default: your files as they are now)") { |v| @options[:head] = v }
        o.on("--ignore JOB", "Skip a job you know is safe. Can be used more than once") { |v| @ignored << v }
        o.on("-v", "--version", "Show the version") { @done = @out.puts(VERSION) || true }
        o.on("-h", "--help", "Show this help") { @done = @out.puts(o) || true }
      end
    end
  end
end
