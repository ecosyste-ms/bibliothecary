# frozen_string_literal: true

module Bibliothecary
  module Parsers
    class Asdf
      include Bibliothecary::Analyser

      def self.file_patterns
        [".tool-versions"]
      end

      def self.mapping
        { match_filename(".tool-versions") => { kind: "manifest", parser: :parse_versions, can_have_lockfile: false } }
      end

      def self.parse_versions(contents, options: {})
        dependencies = []
        contents.each_line do |line|
          name, *versions = line.partition("#").first.split
          versions.each do |version|
            dependencies << Dependency.new(
              platform: platform_name, name: name, requirement: version, type: "runtime",
              direct: true, local: version.start_with?("path:"), source: options[:filename]
            )
          end
        end
        ParserResult.new(dependencies: dependencies)
      end
    end
  end
end
