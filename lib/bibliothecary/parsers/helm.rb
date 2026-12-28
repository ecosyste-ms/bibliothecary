# frozen_string_literal: true

require "yaml"
require "time"

module Bibliothecary
  module Parsers
    class Helm
      include Bibliothecary::Analyser

      # Artifact Hub repository names can differ from the host, path and local Helm alias.
      REPOSITORIES = {
        "https://argoproj.github.io/argo-helm" => "argo",
        "https://charts.bitnami.com/bitnami" => "bitnami",
        "oci://registry-1.docker.io/bitnamicharts" => "bitnami",
        "https://charts.jetstack.io" => "cert-manager",
        "https://grafana.github.io/helm-charts" => "grafana",
        "https://kubernetes.github.io/ingress-nginx" => "ingress-nginx",
        "https://prometheus-community.github.io/helm-charts" => "prometheus-community",
      }.freeze

      def self.package_name(entry)
        name = entry["name"]
        repository = entry["repository"].to_s
        return name if repository.start_with?("file://") || name.to_s.include?("/")

        namespace = entry["artifacthub_repository_name"]
        namespace = REPOSITORIES[repository.delete_suffix("/")] unless namespace.is_a?(String) && namespace.match?(/\A[\w.-]+\z/)
        namespace ? "#{namespace}/#{name}" : name
      end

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
            name: package_name(entry),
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
