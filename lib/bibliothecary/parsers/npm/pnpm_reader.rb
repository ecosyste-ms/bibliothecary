# frozen_string_literal: true

require "yaml"

module Bibliothecary
  module Parsers
    class NPM
      # Build the lockfile directly from YAML events, without a second tree of Psych nodes.
      class PnpmReader < Psych::Handler
        PACKAGE_FIELDS = %w[name version resolution dev dependencies optionalDependencies].freeze

        def self.load(contents)
          catch(:full_yaml) do
            reader = new
            Psych::Parser.new(reader).parse(contents)
            return reader.root
          end
          YAML.load(contents)
        end

        attr_reader :root

        def initialize
          @stack = []
          @scanner = Psych::ScalarScanner.new(Psych::ClassLoader::Restricted.new(["Symbol"], []))
        end

        def start_document(*)
          throw :full_yaml if @root
        end

        def start_mapping(anchor, tag, *)
          throw :full_yaml if anchor || tag
          mapping = {}
          add(mapping)
          @stack << mapping
        end

        def start_sequence(anchor, tag, *)
          throw :full_yaml if anchor || tag
          sequence = []
          add(sequence)
          @stack << sequence
        end

        def end_mapping
          @stack.pop
        end
        alias end_sequence end_mapping

        def alias(*)
          throw :full_yaml
        end

        def scalar(value, anchor, tag, _plain, quoted, _style)
          throw :full_yaml if anchor || tag
          add(quoted ? value : @scanner.tokenize(value))
        end

        def add(value)
          parent = @stack.last
          if parent.nil?
            throw :full_yaml unless value.is_a?(Hash)
            @root = value
          elsif parent.is_a?(Array)
            parent << value
          elsif @key.nil?
            throw :full_yaml unless value.is_a?(String) && value != "<<"
            @key = value
          else
            package_field = @stack.size == 3 && @stack[1].equal?(@root["packages"])
            parent[@key] = value if !package_field || PACKAGE_FIELDS.include?(@key)
            @key = nil
          end
        end
      end
    end
  end
end
