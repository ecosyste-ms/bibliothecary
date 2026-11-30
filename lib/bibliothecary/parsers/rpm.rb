# frozen_string_literal: true

module Bibliothecary
  module Parsers
    class Rpm
      include Bibliothecary::Analyser

      def self.file_patterns
        ["*.spec"]
      end

      def self.mapping
        {
          match_extension(".spec") => {
            kind: "manifest",
            parser: :parse_spec,
            can_have_lockfile: false,
          },
        }
      end

      def self.parse_spec(file_contents, options: {})
        source = options.fetch(:filename, nil)
        dependencies = []

        # Parse BuildRequires (build dependencies)
        file_contents.scan(/^BuildRequires:\s*(.+)$/i) do |match|
          parse_dependency_line(match[0]).each do |dep|
            dependencies << Dependency.new(
              name: dep[:name],
              requirement: dep[:requirement] || "*",
              type: "build",
              source: source,
              platform: platform_name
            )
          end
        end

        # Parse Requires (runtime dependencies), including Requires(pre), Requires(post), etc.
        file_contents.scan(/^Requires(?:\([^)]+\))?:\s*(.+)$/i) do |match|
          parse_dependency_line(match[0]).each do |dep|
            dependencies << Dependency.new(
              name: dep[:name],
              requirement: dep[:requirement] || "*",
              type: "runtime",
              source: source,
              platform: platform_name
            )
          end
        end

        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_dependency_line(line)
        # Dependencies can be comma or whitespace separated. Each dependency can
        # have version constraints like: pkg >= 1.0. Macro text is preserved,
        # while complete macro/file dependencies and rich dependencies are not
        # representable as plain package dependencies.
        tokens = scan_dependency_tokens(line)
        deps = []
        index = 0

        while index < tokens.length
          index += 1 while tokens[index] == ","
          break if index >= tokens.length

          name = tokens[index]
          index += 1
          if name.start_with?("(", "%", "/") || name.match?(/\A[<>=]+/)
            index = consume_constraint(tokens, index)
            next
          end

          requirement = nil
          if tokens[index] =~ /\A[<>=]+\z/ && tokens[index + 1] && tokens[index + 1] != ","
            requirement = "#{tokens[index]} #{tokens[index + 1]}"
            index += 2
          elsif tokens[index] =~ /\A([<>=]+)(\S+)\z/
            requirement = "#{$1} #{$2}"
            index += 1
          end

          deps << { name: name, requirement: requirement }
        end

        deps
      end

      def self.consume_constraint(tokens, index)
        if tokens[index] =~ /\A[<>=]+\z/ && tokens[index + 1] && tokens[index + 1] != ","
          index + 2
        elsif tokens[index] =~ /\A[<>=]+\S+\z/
          index + 1
        else
          index
        end
      end

      def self.scan_dependency_tokens(line)
        tokens = []
        current = +""
        macro_stack = []
        rich_depth = 0
        token_start = true
        index = 0

        flush = lambda do
          unless current.empty?
            tokens << current.dup
            current.clear
          end
        end

        while index < line.length
          char = line[index]

          if macro_stack.empty? && rich_depth.zero? && char =~ /\s/
            flush.call
            token_start = true
            index += 1
            next
          end

          if macro_stack.empty? && rich_depth.zero? && char == ","
            flush.call
            tokens << ","
            token_start = true
            index += 1
            next
          end

          if char == "%" && ["(", "{"].include?(line[index + 1])
            opening = line[index + 1]
            macro_stack << [opening, opening == "(" ? ")" : "}"]
            current << char << opening
            token_start = false
            index += 2
            next
          end

          if macro_stack.any?
            opening, closing = macro_stack.last
            current << char
            if char == opening
              macro_stack << [opening, closing]
            elsif char == closing
              macro_stack.pop
            end
            index += 1
            next
          end

          if char == "(" && token_start
            rich_depth = 1
            current << char
            token_start = false
            index += 1
            next
          end

          if rich_depth.positive?
            current << char
            rich_depth += 1 if char == "("
            rich_depth -= 1 if char == ")"
            index += 1
            next
          end

          current << char
          token_start = false
          index += 1
        end

        flush.call
        tokens
      end

    end
  end
end
