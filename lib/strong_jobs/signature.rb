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

  # The arguments a method accepts, in the order Ruby allows: perform(first, optional = nil, *rest, last, keyword:).
  Signature = Data.define(:first, :optional, :rest, :last, :required_keywords, :optional_keywords, :keyword_rest, :source) do
    def self.from(node)
      params = node.parameters
      names = ->(list) { (list || []).map { |p| p.respond_to?(:name) ? p.name : nil } }
      required, optional = (params&.keywords || []).partition { |k| k.is_a?(Prism::RequiredKeywordParameterNode) }
      forwards = params&.keyword_rest.is_a?(Prism::ForwardingParameterNode)

      new(
        first: names.(params&.requireds),
        optional: names.(params&.optionals),
        rest: !params&.rest.nil? || forwards,
        last: names.(params&.posts),
        required_keywords: names.(required),
        optional_keywords: names.(optional),
        keyword_rest: params&.keyword_rest.is_a?(Prism::KeywordRestParameterNode) || forwards,
        source: "#{node.name}#{"(#{params.slice.scrub.gsub(/\s+/, " ")})" if params}"
      )
    end

    def required = first + last
    def positional = first + optional + last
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
      extra = rest ? [] : sender.filled(sent).drop(positional.size).compact
      extra += sent_keywords - keywords unless keyword_rest || takes_as_hash?(arguments)
      extra
    end

    # True if this method would get the call's keywords as one hash, and has room for it.
    def takes_as_hash?(arguments)
      count, = received(arguments)
      count > arguments.count && count <= max
    end

    # The fewest and the most arguments a caller could have passed.
    def possible_arguments(limit)
      most = rest ? [positional.size, limit].max : positional.size
      [
        Arguments.new(count: required.size, keywords: required_keywords, dynamic: false),
        Arguments.new(count: most, keywords:, dynamic: false)
      ].uniq
    end

    # Which argument each value lands in when a call sends `count` of them. nil means *rest, or no name.
    # Ruby fills the required ones first, then the optional ones from the left.
    def filled(count)
      spare = [count - required.size, 0].max
      first + optional.first(spare) + [nil] * [spare - optional.size, 0].max + last
    end

    # The first value that would land in a different argument than it was sent for, as [sent for, lands in].
    # A new name in the same place looks like a rename, so it only counts if either method also has the other name.
    def misplaced(other, arguments)
      count, other_count = received(arguments).first, other.received(arguments).first
      both = [count, other_count].min
      filled(count).first(both).zip(other.filled(other_count)).find do |name, landed|
        name != landed && ((name && other.names.include?(name)) || (landed && names.include?(landed)))
      end
    end

    def names = positional + keywords

    # True if the same argument can get a different value depending on how many are sent.
    # In perform(user, format = nil, size), size is the second value or the third.
    def shifts? = rest || (optional.any? && last.any?)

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
