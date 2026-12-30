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
      findings = Checker.new(repository.before, repository.after).findings
      findings.reject! { |f| @ignored.include?(f.job) }
      @out.puts Report.new(findings)
      findings.empty? ? 0 : 1
    rescue Error, OptionParser::ParseError => e
      @err.puts e.message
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
