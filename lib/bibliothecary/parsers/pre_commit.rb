# frozen_string_literal: true

require "uri"
require "yaml"
require "tomlrb"

module Bibliothecary
  module Parsers
    class PreCommit
      include Bibliothecary::Analyser

      def self.platform_name
        "pre-commit"
      end

      def self.file_patterns
        [".pre-commit-config.yaml", "prek.toml"]
      end

      def self.mapping
        {
          match_filename(".pre-commit-config.yaml") => { kind: "manifest", parser: :parse_yaml, can_have_lockfile: false },
          match_filename("prek.toml") => { kind: "manifest", parser: :parse_toml, can_have_lockfile: false },
        }
      end

      def self.parse_yaml(contents, options: {})
        config = YAML.safe_load(contents)
        repositories(config.is_a?(Array) ? config : config.fetch("repos", []), options[:filename])
      end

      def self.parse_toml(contents, options: {})
        repositories(Tomlrb.parse(contents).fetch("repos", []), options[:filename])
      end

      def self.repositories(repos, source)
        dependencies = repos.filter_map do |entry|
          repo = entry["repo"].to_s
          next if repo.empty? || %w[local meta builtin].include?(repo)

          if repo.include?("://")
            uri = URI.parse(repo)
            next unless uri.host && uri.scheme != "file"

            repo = "#{uri.host}#{uri.path}"
          else
            repo = repo.sub(/\A[^@\/]+@([^:]+):/, '\1/').split(/[?#]/, 2).first
          end
          Dependency.new(
            platform: platform_name, name: repo, requirement: entry["rev"]&.to_s,
            type: "development", direct: true, source: source
          )
        end
        ParserResult.new(dependencies: dependencies)
      end
    end
  end
end
