# frozen_string_literal: true

require "yaml"
require "date"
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

      def self.package_name(entry, repository)
        name = entry["name"]
        return name if repository.start_with?("file://") || name.include?("/")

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

      def self.related_file_group(info)
        [self, File.basename(info.relative_path, ".*")]
      end

      def self.load_chart(contents)
        YAML.safe_load(contents, permitted_classes: [Date, Time], aliases: true)
      end

      def self.helm_requirements?(contents)
        return false unless contents.include?("dependencies")

        doc = load_chart(contents)
        doc.is_a?(Hash) && doc["dependencies"].is_a?(Array) &&
          doc["dependencies"].all? { |dep| dep.is_a?(Hash) && dep.key?("name") }
      rescue Psych::Exception
        false
      end

      def self.parse_chart(contents, options: {})
        chart = load_chart(contents)
        raise ArgumentError, "Expected a Helm chart mapping" unless chart.is_a?(Hash)

        entries = chart.fetch("dependencies", [])
        raise ArgumentError, "Expected a Helm dependency list" unless entries.is_a?(Array)

        dependencies = entries.map do |entry|
          unless entry.is_a?(Hash) && entry["name"].is_a?(String) && !entry["name"].strip.empty?
            raise ArgumentError, "Expected a named Helm dependency"
          end

          unless entry["repository"].nil? || entry["repository"].is_a?(String)
            raise ArgumentError, "Expected a Helm repository string"
          end
          version = entry["version"]
          unless version.nil? || version.is_a?(String) || version.is_a?(Numeric) || version.is_a?(Date)
            raise ArgumentError, "Expected a Helm version scalar"
          end
          repository = entry["repository"].to_s.strip

          Dependency.new(
            platform: platform_name,
            name: package_name(entry, repository),
            requirement: version&.to_s,
            type: "runtime",
            local: repository.empty? || repository.start_with?("file://"),
            source: options[:filename]
          )
        end
        ParserResult.new(project_name: chart["name"], dependencies: dependencies)
      end
    end
  end
end
