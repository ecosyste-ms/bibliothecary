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
        # have version constraints like: pkg >= 1.0. Macro and rich-dependency
        # spans are not representable as plain package dependencies.
        line = remove_balanced_spans(line, "(", ")", prefix: "%", replacement: "\u0001")
        line = remove_balanced_spans(line, "{", "}", prefix: "%", replacement: "\u0001")
        deps = []

        line.split(",").each do |part|
          part = part.strip
          next if part.empty?
          next if part.start_with?("(")

          tokens = part.split
          index = 0
          while index < tokens.length
            name = tokens[index]
            index += 1
            next if name.start_with?("%", "/") || name.include?("\u0001")
            next if name =~ /\A[<>=]+\z/
            next if name =~ /\A([<>=]+)(\S+)\z/

            requirement = nil
            if tokens[index] =~ /\A[<>=]+\z/ && tokens[index + 1]
              requirement = "#{tokens[index]} #{tokens[index + 1]}"
              index += 2
            elsif tokens[index] =~ /\A([<>=]+)(\S+)\z/
              requirement = "#{$1} #{$2}"
              index += 1
            end

            deps << { name: name, requirement: requirement }
          end
        end

        deps
      end

      def self.remove_balanced_spans(text, opening, closing, prefix: nil, replacement: nil)
        result = +""
        index = 0
        start = "#{prefix}#{opening}"

        while index < text.length
          unless text[index, start.length] == start
            result << text[index]
            index += 1
            next
          end

          depth = 0
          scan = index + prefix.to_s.length
          end_index = nil
          while scan < text.length
            if text[scan] == opening
              depth += 1
            elsif text[scan] == closing
              depth -= 1
              if depth.zero?
                end_index = scan
                break
              end
            end
            scan += 1
          end

          if end_index
            result << replacement if replacement
            index = end_index + 1
          else
            result << text[index]
            index += 1
          end
        end

        result
      end
    end
  end
end
