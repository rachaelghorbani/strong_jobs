require "prism"

module StrongJobs
  Method = Data.define(:name, :signature, :owner, :path, :line)

  # A class or module as one file defines it. Ruby lets several files add to the same class.
  Definition = Data.define(:name, :superclass, :includes, :methods, :nesting)

  # A call on a class, like ExportJob.perform_later(user).
  Call = Data.define(:constant, :nesting, :name, :arguments, :runs_now, :path, :line)

  # A class used as a value, like `job_class = ExportJob`.
  Reference = Data.define(:constant, :nesting)

  # Reads one Ruby file, without running it, and records what the checks need.
  class SourceFile < Prism::Visitor
    attr_reader :definitions, :calls, :references, :errors

    def initialize(path, source)
      @path = path
      @definitions, @calls, @references = [], [], []
      @nesting = []
      @current = nil
      @singleton = false
      @run_now = {}.compare_by_identity
      @receivers = {}.compare_by_identity

      result = Prism.parse(source)
      @errors = result.errors.map(&:message)
      result.value.accept(self)
    end

    def visit_class_node(node)
      superclass = constant_name(node.superclass)
      visit(node.superclass) unless superclass
      define(node, superclass)
    end

    def visit_module_node(node) = define(node, nil)

    def visit_singleton_class_node(node)
      before, @singleton = @singleton, true
      super
      @singleton = before
    end

    def visit_def_node(node)
      if @current && !@singleton && node.receiver.nil?
        @current.methods[node.name] = Method.new(name: node.name, signature: Signature.from(node),
                                                 owner: @current.name, path: @path, line: node.location.start_line)
      end
      super
    end

    def visit_constant_read_node(node) = refer(node)

    def visit_constant_path_node(node)
      constant_name(node) ? refer(node) : super
    end

    def visit_call_node(node)
      # ExportJob.new(user).perform_now never goes through the queue.
      @run_now[node.receiver] = true if %i[perform perform_now].include?(node.name)

      include_modules(node) if node.receiver.nil?
      record_call(node)
      super
    end

    private

    def define(node, superclass)
      name = full_name(constant_name(node.constant_path) || "?")
      before = [@current, @singleton]
      @current = Definition.new(name:, superclass:, includes: [], methods: {}, nesting: @nesting.dup)
      @singleton = false
      @definitions << @current
      @nesting.unshift(name)
      visit(node.body)
      @nesting.shift
      @current, @singleton = before
    end

    def full_name(name)
      return name.delete_prefix("::") if name.start_with?("::") || @nesting.empty?
      "#{@nesting.first}::#{name}"
    end

    def constant_name(node)
      node.full_name if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      nil
    end

    def refer(node)
      @references << Reference.new(constant: constant_name(node), nesting: @nesting.dup) unless @receivers.key?(node)
    end

    def record_call(node)
      receiver = node.receiver
      # ExportJob.set(wait: 1.day).perform_later leads back to ExportJob.
      receiver = receiver.receiver while receiver.is_a?(Prism::CallNode) && receiver.name == :set

      if (constant = constant_name(receiver))
        @receivers[receiver] = true
      elsif node.name == :perform_later && @current && own_class?(receiver)
        constant = "::#{@current.name}"
      else
        return
      end

      @calls << Call.new(constant:, nesting: @nesting.dup, name: node.name, arguments: Arguments.from(node.arguments),
                         runs_now: node.name == :perform_now || @run_now.key?(node),
                         path: @path, line: node.location.start_line)
    end

    # Inside the job itself: perform_later(...) or self.class.perform_later(...)
    def own_class?(node)
      return true if node.nil? || node.is_a?(Prism::SelfNode)
      node.is_a?(Prism::CallNode) && node.name == :class && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
    end

    def include_modules(node)
      return unless @current && %i[include prepend].include?(node.name)
      (node.arguments&.arguments || []).each { |a| @current.includes << (constant_name(a) || "?") }
    end
  end
end
