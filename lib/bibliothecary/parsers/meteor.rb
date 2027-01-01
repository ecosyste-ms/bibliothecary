# frozen_string_literal: true

require "json"

module Bibliothecary
  module Parsers
    class Meteor
      include Bibliothecary::Analyser

      def self.file_patterns
        ["versions.json"]
      end

      def self.mapping
        {
          match_filename("versions.json") => {
            kind: "manifest",
            parser: :parse_manifest,
            can_have_lockfile: false,
          },
        }
      end

      def self.match_info?(info)
        return false unless super

        contents = info.contents
        return true unless contents && contents.encoding.ascii_compatible? && contents.valid_encoding?
        return true unless contents.lstrip.start_with?("[")

        !JSON.parse(contents).is_a?(Array)
      rescue SystemCallError, EncodingError, JSON::ParserError
        true # Report read and parse errors per file during analysis.
      end

      def self.parse_manifest(file_contents, options: {})
        manifest = JSON.parse(file_contents)
        dependencies = manifest.fetch("dependencies", {}).map do |name, requirement|
          Dependency.new(
            name: name,
            requirement: requirement,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      end
    end
  end
end
