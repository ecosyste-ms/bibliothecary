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


      DEPENDENCY_TABLE_TYPES = {
        "dependencies" => "runtime",
        "dev-dependencies" => "development",
        "build-dependencies" => "build",
      }.freeze

      def self.parse_manifest(file_contents, options: {})
        manifest = Tomlrb.parse(file_contents)
        source = options.fetch(:filename, nil)

        parsed_dependencies = DEPENDENCY_TABLE_TYPES.flat_map do |table, type|
          parse_dependency_table(manifest[table], type, source)
        end

        manifest.fetch("target", {}).each_value do |target|
          next unless target.is_a?(Hash)

          DEPENDENCY_TABLE_TYPES.each do |table, type|
            parsed_dependencies.concat(parse_dependency_table(target[table], type, source))
          end
        end

        ParserResult.new(dependencies: parsed_dependencies)
      end

      def self.parse_dependency_table(deps, type, source)
        return [] if deps.nil?

        deps.map do |name, requirement|
          dependency_name = name
          original_name = nil
          local = nil
          optional = nil

          if requirement.respond_to?(:fetch)
            dependency_name = requirement["package"] || name
            original_name = name if dependency_name != name
            local = true if requirement.key?("path")
            optional = requirement["optional"]
            requirement = requirement["version"]
          end

          Dependency.new(
            name: dependency_name,
            requirement: requirement,
            original_name: original_name,
            local: local,
            optional: optional,
            type: type,
            source: source,
            platform: platform_name
          )
        end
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
