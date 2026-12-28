# frozen_string_literal: true

require "yaml"

module Bibliothecary
  module Parsers
    class Buf
      include Bibliothecary::Analyser

      def self.file_patterns
        %w[buf.yaml buf.lock]
      end

      def self.mapping
        {
          match_filename("buf.yaml") => { kind: "manifest", parser: :parse_manifest },
          match_filename("buf.lock") => { kind: "lockfile", parser: :parse_lock },
        }
      end

      def self.read_document(contents, default_version: nil)
        doc = YAML.safe_load(contents)
        raise ArgumentError, "Unsupported Buf version" unless %w[v1beta1 v1 v2].include?(doc.fetch("version", default_version))

        doc
      end

      def self.module_reference(value)
        return unless value.is_a?(String)

        registry, owner, mod = value.split("/", 3)
        return unless registry&.match?(/\A(?:[\w.-]+|\[[\da-fA-F:]+\])(?::\d+)?\z/) && mod

        name, ref = mod.split(":", 2)
        return if [registry, owner, name].any? { |part| [nil, ".", ".."].include?(part) }
        return unless [owner, name].all? { |part| part.match?(/\A[\w.-]+\z/) }
        return if ref && (ref.empty? || ref.match?(/[:\s]/))

        [[registry, owner, name].join("/"), ref]
      end

      def self.parse_manifest(contents, options: {})
        doc = read_document(contents)
        deps = Array(doc["deps"]).filter_map do |entry|
          name, ref = module_reference(entry)
          next unless name

          Dependency.new(name: name, requirement: ref || "*", type: "build", direct: true,
                         platform: platform_name, source: options[:filename])
        end
        ParserResult.new(dependencies: deps, project_name: doc["name"])
      end

      def self.parse_lock(contents, options: {})
        doc = read_document(contents, default_version: "v1beta1")
        deps = Array(doc["deps"]).filter_map do |pin|
          next unless pin.is_a?(Hash) && pin["commit"].to_s.match?(/\A[\da-fA-F]{32}\z/)

          raw = doc["version"] == "v2" ? pin["name"] : pin.values_at("remote", "owner", "repository").join("/")
          name, ref = module_reference(raw)
          next unless name && !ref

          Dependency.new(name: name, requirement: pin["commit"].to_s, integrity: pin["digest"],
                         type: "build", platform: platform_name, source: options[:filename])
        end
        ParserResult.new(dependencies: deps)
      end
    end
  end
end
