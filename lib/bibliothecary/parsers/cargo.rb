# frozen_string_literal: true

module Bibliothecary
  module Parsers
    class Cargo
      include Bibliothecary::Analyser

      def self.file_patterns
        ["Cargo.toml", "Cargo.lock"]
      end

      def self.mapping
        {
          match_filename("Cargo.toml") => {
            kind: "manifest",
            parser: :parse_manifest,
          },
          match_filename("Cargo.lock") => {
            kind: "lockfile",
            parser: :parse_lockfile,
          },
        }
      end


      def self.parse_manifest(file_contents, options: {})
        manifest = Tomlrb.parse(file_contents)

        parsed_dependencies = []

        manifest.values_at("dependencies", "dev-dependencies").each_with_index do |deps, index|
          next if deps.nil?

          parsed_dependencies << deps.map do |name, requirement|
            if requirement.respond_to?(:fetch)
              requirement = requirement["version"] or next
            end

            Dependency.new(
              name: name,
              requirement: requirement,
              type: index.zero? ? "runtime" : "development",
              source: options.fetch(:filename, nil),
              platform: platform_name
            )
          end
        end

        dependencies = parsed_dependencies.flatten.compact
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_lockfile(file_contents, options: {})
        dependencies = []
        # Split into [[package]] blocks and extract fields from each
        file_contents.split(/\[\[package\]\]/).drop(1).each do |block|
          name = block[/name\s*=\s*"([^"]+)"/, 1]
          version = block[/version\s*=\s*"([^"]+)"/, 1]
          source = block[/source\s*=\s*"([^"]+)"/, 1]
          checksum = block[/checksum\s*=\s*"([^"]+)"/, 1]

          # Skip packages without a registry source (local/workspace packages)
          next unless source&.start_with?("registry+")

          dependencies << Dependency.new(
            name: name,
            requirement: version,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name,
            integrity: checksum ? "sha256=#{checksum}" : nil
          )
        end
        ParserResult.new(dependencies: dependencies)
      end
    end
  end
end
