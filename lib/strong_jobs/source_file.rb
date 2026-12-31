require "prism"

module StrongJobs
  # A method that jobs can run, and where it's written.
  MethodDefinition = Data.define(:name, :signature, :owner, :path, :line)

  # A class or module as one file defines it. Ruby lets several files add to the same class.
  Definition = Data.define(:name, :superclass, :prepends, :includes, :retries, :methods, :nesting)

  # A call on a class, like ExportJob.perform_later(user).
  # runs_now is the method's name if the job runs on the spot, like :perform_now, or nil.
  Call = Data.define(:constant, :nesting, :name, :arguments, :runs_now, :path, :line)

  # A class used as a value, like `job_class = ExportJob` or "ExportJob".constantize.
  Reference = Data.define(:constant, :nesting)

  # Reads one Ruby file, without running it, and records what the checks need.
  class SourceFile < Prism::Visitor
    SENDS = %i[public_send send __send__].freeze
    # Calls that may queue the job without us seeing how.
    INDIRECT = [*SENDS, :method, :public_method].freeze
    # Sidekiq's own ways to queue a job. push_bulk comes from the sidekiq-bulk gem.
    SIDEKIQ_QUEUES = %i[perform_async perform_in perform_at perform_bulk push_bulk].freeze
    RUN_NOW = %i[perform_now perform_inline perform_sync].freeze

    attr_reader :path, :definitions, :calls, :references, :errors, :error_lines

    def initialize(path, source)
      @path = path
      @definitions, @calls, @references = [], [], []
      @nesting = []
      @current = nil
      @singleton = false
      @run_now = {}.compare_by_identity
      @receivers = {}.compare_by_identity

      result = Prism.parse(source)
      # A file can say it's in another encoding. Mixing those with UTF-8 crashes, so turn it into UTF-8 first.
      if result.encoding != Encoding::UTF_8
        source = source.dup.force_encoding(result.encoding).encode("UTF-8", invalid: :replace, undef: :replace)
        result = Prism.parse(source, encoding: false)
      end
      @errors = result.errors.map(&:message)
      @error_lines = result.errors.map { |e| e.location.start_line }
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
        @current.methods[node.name] = MethodDefinition.new(
          name: node.name, signature: Signature.from(node), owner: @current.name, path: @path, line: node.location.start_line
        )
      end
      super
    end

    def visit_constant_read_node(node) = refer(node)

    def visit_constant_path_node(node)
      constant_name(node) ? refer(node) : super
    end

    def visit_string_node(node)
      name = node.unescaped.scrub
      @references << Reference.new(constant: "::#{name}", nesting: []) if name.match?(/\A[A-Z]\w*(::[A-Z]\w*)*\z/)
    end

    def visit_call_node(node)
      # ExportJob.new(user).perform_now never goes through the queue.
      @run_now[node.receiver] = node.name if %i[perform perform_now].include?(node.name)

      include_modules(node) if node.receiver.nil?
      @current.retries << node.name if @current && %i[retry_on retry_job].include?(node.name)
      record_call(node)
      super
    end

    private

    def define(node, superclass)
      name = full_name(constant_name(node.constant_path) || "?")
      before = [@current, @singleton]
      @current = Definition.new(name:, superclass:, prepends: [], includes: [], retries: [], methods: {}, nesting: @nesting.dup)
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
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError, Prism::ConstantPathNode::MissingNodesInConstantPathError
      nil
    end

    def refer(node)
      @references << Reference.new(constant: constant_name(node), nesting: @nesting.dup) unless @receivers.key?(node)
    end

    def record_call(node)
      name, arguments = node.name, node.arguments&.arguments || []
      # ExportJob.public_send(:perform_later, user) is the same as ExportJob.perform_later(user).
      if SENDS.include?(name) && (arguments.first.is_a?(Prism::SymbolNode) || arguments.first.is_a?(Prism::StringNode))
        name, arguments = arguments.first.unescaped.scrub.to_sym, arguments.drop(1)
      end

      receiver = node.receiver
      # ExportJob.set(wait: 1.day).perform_later leads back to ExportJob.
      while receiver.is_a?(Prism::CallNode) && receiver.name == :set
        @receivers[receiver] = true
        receiver = receiver.receiver
      end

      if (constant = constant_name(receiver))
        # Left out of @receivers, the class counts as passed around. That includes a saved `ExportJob.set(...)`.
        @receivers[receiver] = true unless INDIRECT.include?(name) || (name == :set && !@receivers.key?(node))
      elsif [:perform_later, *SIDEKIQ_QUEUES].include?(name) && @current && own_class?(receiver)
        constant = "::#{@current.name}"
      else
        return
      end

      lists = SIDEKIQ_QUEUES.include?(name) ? sidekiq_arguments(name, arguments, node.block) : [Arguments.from(arguments)]
      lists.each do |list|
        @calls << Call.new(constant:, nesting: @nesting.dup, name:, arguments: list,
                           runs_now: RUN_NOW.include?(name) ? name : @run_now[node],
                           path: @path, line: node.location.start_line)
      end
    end

    # What Sidekiq gives perform, for each job the call queues.
    def sidekiq_arguments(name, nodes, block)
      first = nodes.first
      lists = case name
      when :perform_bulk then lists_in(first)
      when :push_bulk then list_from(block)
      when :perform_in, :perform_at
        # The delay comes first, unless it's somewhere inside *args or `...`.
        [first.is_a?(Prism::SplatNode) || first.is_a?(Prism::ForwardingArgumentsNode) ? nodes : nodes.drop(1)]
      else [nodes]
      end
      return [Arguments.new(count: 0, keywords: [], dynamic: true)] unless lists

      lists.map { |list| Arguments.from(list.last.is_a?(Prism::KeywordHashNode) ? [*list[...-1], one_hash(list.last)] : list) }
    end

    # The lists in [[1, 2], [3, 4]] or ids.map { |id| [id, 2] }, or nil if we can't read them.
    def lists_in(node)
      if node.is_a?(Prism::ArrayNode)
        node.elements.map(&:elements) if node.elements.all?(Prism::ArrayNode)
      elsif node.is_a?(Prism::CallNode) && %i[map collect filter_map].include?(node.name)
        list_from(node.block)
      end
    end

    # The list a block ends with. With `next`, it could give something else.
    def list_from(block)
      return unless block.is_a?(Prism::BlockNode) && block.body.is_a?(Prism::StatementsNode)
      last = block.body.body.last
      [last.elements] if last.is_a?(Prism::ArrayNode) && !next_in?(block)
    end

    def next_in?(node) = node.is_a?(Prism::NextNode) || node.compact_child_nodes.any? { |child| next_in?(child) }

    # Sidekiq sends keywords as one last hash, so one pair stands in for all of them. With only **options, there may be no hash.
    def one_hash(node) = node.elements.find { |e| e.is_a?(Prism::AssocNode) } || node.elements.first

    # Inside the job itself: perform_later(...) or self.class.perform_later(...)
    def own_class?(node)
      return true if node.nil? || node.is_a?(Prism::SelfNode)
      node.is_a?(Prism::CallNode) && node.name == :class && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
    end

    def include_modules(node)
      return unless @current && %i[include prepend].include?(node.name)
      modules = (node.arguments&.arguments || []).filter_map { |a| constant_name(a) }
      (node.name == :prepend ? @current.prepends : @current.includes).unshift(*modules)
    end
  end
end
