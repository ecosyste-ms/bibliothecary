# frozen_string_literal: true

require "yaml"
require "time"

module Bibliothecary
  module Parsers
    class Helm
      include Bibliothecary::Analyser

      def self.file_patterns
        %w[Chart.yaml Chart.lock requirements.yaml requirements.lock]
      end

      def self.mapping
        {
          match_filename("Chart.yaml") => { kind: "manifest", parser: :parse_chart },
          match_filename("Chart.lock") => { kind: "lockfile", parser: :parse_chart },
          match_filename("requirements.yaml") => { kind: "manifest", parser: :parse_chart, content_matcher: :helm_requirements? },
          match_filename("requirements.lock") => { kind: "lockfile", parser: :parse_chart, content_matcher: :helm_requirements? },
        }
      end

      def self.helm_requirements?(contents)
        return false unless contents.include?("dependencies")

        doc = YAML.safe_load(contents, permitted_classes: [Time])
        doc.is_a?(Hash) && doc["dependencies"].is_a?(Array) &&
          doc["dependencies"].all? { |dep| dep.is_a?(Hash) && dep.key?("name") }
      rescue Psych::Exception
        false
      end

      def self.parse_chart(contents, options: {})
        chart = YAML.safe_load(contents, permitted_classes: [Time])
        dependencies = (chart["dependencies"] || []).filter_map do |entry|
          next if entry["name"].to_s.empty?

          Dependency.new(
            platform: platform_name,
            name: entry["name"],
            requirement: entry["version"]&.to_s,
            type: "runtime",
            local: entry["repository"].to_s.start_with?("file://"),
            source: options[:filename]
          )
        end
        ParserResult.new(project_name: chart["name"], dependencies: dependencies)
      end
    end
  end
end
