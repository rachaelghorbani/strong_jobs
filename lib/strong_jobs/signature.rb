module StrongJobs
  # The arguments one call passes: how many positional ones, and which keywords.
  # A call is dynamic when the code alone can't tell us, as in perform_later(*args).
  Arguments = Data.define(:count, :keywords, :dynamic) do
    def self.from(nodes)
      keywords = []
      dynamic = false

      if nodes.last.is_a?(Prism::KeywordHashNode)
        *nodes, hash = nodes
        hash.elements.each do |element|
          key = element.key if element.is_a?(Prism::AssocNode)
          key.is_a?(Prism::SymbolNode) ? keywords << key.unescaped.scrub.to_sym : dynamic = true
        end
      end
      dynamic ||= nodes.any? { |n| n.is_a?(Prism::SplatNode) || n.is_a?(Prism::ForwardingArgumentsNode) }

      new(count: nodes.size, keywords:, dynamic:)
    end
  end

  # The arguments a method accepts.
  Signature = Data.define(:required, :optional, :rest, :required_keywords, :optional_keywords, :keyword_rest, :source) do
    def self.from(node)
      params = node.parameters
      names = ->(list) { (list || []).map { |p| p.respond_to?(:name) ? p.name : nil } }
      required, optional = (params&.keywords || []).partition { |k| k.is_a?(Prism::RequiredKeywordParameterNode) }
      forwards = params&.keyword_rest.is_a?(Prism::ForwardingParameterNode)

      new(
        required: names.(params&.requireds) + names.(params&.posts),
        optional: names.(params&.optionals),
        rest: !params&.rest.nil? || forwards,
        required_keywords: names.(required),
        optional_keywords: names.(optional),
        keyword_rest: params&.keyword_rest.is_a?(Prism::KeywordRestParameterNode) || forwards,
        source: "#{node.name}#{"(#{params.slice.scrub.gsub(/\s+/, " ")})" if params}"
      )
    end

    def positional = required + optional
    def keywords = required_keywords + optional_keywords
    def max = rest ? Float::INFINITY : positional.size

    def takes_keywords? = keywords.any? || keyword_rest

    # How many positional arguments and which keywords this method would get from a call.
    # Ruby turns keywords into one last hash when a method takes no keywords.
    def received(arguments)
      return [arguments.count, arguments.keywords] if takes_keywords? || arguments.keywords.empty?
      [arguments.count + 1, []]
    end

    # Returns nil if Ruby would accept the call, or [kind, error message].
    def problem_with(arguments)
      count, passed = received(arguments)
      missing = required_keywords - passed
      unknown = keyword_rest ? [] : passed - keywords

      if count < required.size
        [:missing_arguments, count_error(count)]
      elsif count > max
        [:extra_arguments, count_error(count)]
      elsif missing.any?
        [:missing_keywords, "ArgumentError: missing keyword#{"s" if missing.size > 1}: #{list(missing)}"]
      elsif unknown.any?
        [:unknown_keywords, "ArgumentError: unknown keyword#{"s" if unknown.size > 1}: #{list(unknown)}"]
      end
    end

    # Names of arguments this method needs that the call doesn't send.
    def missing_from(arguments) = required.drop(received(arguments).first) + (required_keywords - arguments.keywords)

    # Names of arguments the call sends that this method doesn't take. The call only has names for
    # keywords, so the other names come from the method it was written for.
    def not_taken_from(arguments, sender)
      sent, sent_keywords = sender.received(arguments)
      extra = rest ? [] : sender.positional.first(sent).drop(positional.size)
      extra += sent_keywords - keywords unless keyword_rest || received(arguments).first.between?(arguments.count + 1, max)
      extra
    end

    # The fewest and the most arguments a caller could have passed.
    def possible_arguments(limit)
      most = rest ? [positional.size, limit].max : positional.size
      [
        Arguments.new(count: required.size, keywords: required_keywords, dynamic: false),
        Arguments.new(count: most, keywords:, dynamic: false)
      ].uniq
    end

    # True if a value passed for one argument would now land in a different one.
    def reordered_by?(other, count)
      old_names, new_names = positional, other.positional
      old_names.first(count).each_with_index.any? do |name, i|
        next if name == new_names[i]
        new_names.include?(name) || old_names.include?(new_names[i])
      end
    end

    # True if both methods take an argument with the same name in different positions.
    def moves?(other)
      (positional & other.positional).compact.any? { |name| positional.index(name) != other.positional.index(name) }
    end

    # Names that are positional in one method and keywords in the other.
    def switched(other) = (positional & other.keywords) | (keywords & other.positional)

    private

    def list(names) = names.map(&:inspect).join(", ")

    def count_error(count)
      expected = if rest then "#{required.size}+"
      elsif optional.any? then "#{required.size}..#{max}"
      else required.size
      end
      if required_keywords.any?
        keywords = "; required keyword#{"s" if required_keywords.size > 1}: #{required_keywords.join(", ")}"
      end
      "ArgumentError: wrong number of arguments (given #{count}, expected #{expected}#{keywords})"
    end
  end
end
