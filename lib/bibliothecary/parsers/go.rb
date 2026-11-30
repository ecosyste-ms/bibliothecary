# frozen_string_literal: true

require "yaml"
require "json"

module Bibliothecary
  module Parsers
    class Go
      include Bibliothecary::Analyser

      GPM_REGEXP = /^(.+)\s+(.+)$/
      GOMOD_COMMENT_REGEXP = /(\/\/(.*))/
      GOMOD_REPLACEMENT_SEPARATOR_REGEXP = /\s=>\s/
      GOMOD_DEP_REGEXP = /(?<name>\S+)\s?(?<requirement>[^\s=>]+)?\s*(?<indirect>\/\/\s+indirect)?/ # the " =>" negative character class is to make sure we don't capture the delimiter for "replace" deps
      GOMOD_SINGLELINE_DEP_REGEXP = /^(?<category>require|exclude|replace|retract)\s+#{GOMOD_DEP_REGEXP}.*$/
      GOMOD_MULTILINE_DEP_REGEXP = /^#{GOMOD_DEP_REGEXP}.*$/
      GOMOD_MULTILINE_START_REGEXP = /^(?<category>require|exclude|replace|retract)\s*\(/
      GOMOD_EMPTY_BLOCK_REGEXP = /^(?:require|exclude|replace|retract)\s*\(\s*\)\s*(?:\/\/.*)?$/
      GOMOD_MULTILINE_END_REGEXP = /^\)/
      GOSUM_REGEXP = /^(.+)\s+(.+)\s+(.+)$/

      def self.file_patterns
        ["go.mod", "go.sum", "glide.yaml", "glide.lock", "Godeps/Godeps.json", "Godeps", "vendor/manifest", "vendor/vendor.json", "Gopkg.toml", "Gopkg.lock", "go-resolved-dependencies.json"]
      end

      def self.mapping
        {
          # Go Modules (recommended)
          match_filename("go.mod") => {
            kind: "manifest",
            parser: :parse_go_mod,
          },
          match_filename("go.sum") => {
            kind: "lockfile",
            parser: :parse_go_sum,
          },
          # Glide (unmaintained: https://github.com/Masterminds/glide#go-modules)
          match_filename("glide.yaml") => {
            kind: "manifest",
            parser: :parse_glide_yaml,
          },
          match_filename("glide.lock") => {
            kind: "lockfile",
            parser: :parse_glide_lockfile,
          },
          # Godep (unmaintained: https://github.com/tools/godep)
          match_filename("Godeps/Godeps.json") => {
            kind: "manifest",
            parser: :parse_godep_json,
          },
          match_filename("Godeps", case_insensitive: true) => {
            kind: "manifest",
            parser: :parse_gpm,
          },
          # Govendor (unmaintained: https://github.com/kardianos/govendor)
          match_filename("vendor/manifest") => {
            kind: "manifest",
            parser: :parse_gb_manifest,
          },
          match_filename("vendor/vendor.json") => {
            kind: "manifest",
            parser: :parse_govendor,
          },
          # Go dep (deprecated: https://github.com/golang/dep#dep)
          match_filename("Gopkg.toml") => {
            kind: "manifest",
            parser: :parse_dep_toml,
          },
          match_filename("Gopkg.lock") => {
            kind: "lockfile",
            parser: :parse_dep_lockfile,
          },
          match_filename("go-resolved-dependencies.json") => {
            kind: "lockfile",
            parser: :parse_go_resolved,
          },
        }
      end


      def self.parse_godep_json(file_contents, options: {})
        manifest = JSON.parse file_contents
        dependencies = map_dependencies(manifest, "Deps", "ImportPath", "Rev", "runtime", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_gpm(file_contents, options: {})
        deps = []
        file_contents.split("\n").each do |line|
          match = line.gsub(/(\#(.*))/, "").match(GPM_REGEXP)
          next unless match

          deps << Dependency.new(
            name: match[1].strip,
            requirement: match[2].strip,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: deps)
      end

      def self.parse_govendor(file_contents, options: {})
        manifest = JSON.parse file_contents
        dependencies = map_dependencies(manifest, "package", "path", "revision", "runtime", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_glide_yaml(file_contents, options: {})
        manifest = YAML.load file_contents
        dependencies = map_dependencies(manifest, "import", "package", "version", "runtime", options.fetch(:filename, nil)) +
                       map_dependencies(manifest, "devImports", "package", "version", "development", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_glide_lockfile(file_contents, options: {})
        # glide.lock files contain an "updated" Time field, but Ruby 3.2+ requires us to safelist that class
        manifest = YAML.load file_contents, permitted_classes: [Time]
        dependencies = map_dependencies(manifest, "imports", "name", "version", "runtime", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_gb_manifest(file_contents, options: {})
        manifest = JSON.parse file_contents
        dependencies = map_dependencies(manifest, "dependencies", "importpath", "revision", "runtime", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_dep_toml(file_contents, options: {})
        manifest = Tomlrb.parse file_contents
        dependencies = map_dependencies(manifest, "constraint", "name", "version", "runtime", options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_dep_lockfile(file_contents, options: {})
        dependencies = []
        # Split into [[projects]] blocks and extract fields from each
        file_contents.split(/\[\[projects\]\]/).drop(1).each do |block|
          name = block[/name\s*=\s*"([^"]+)"/, 1]
          revision = block[/revision\s*=\s*"([^"]+)"/, 1]

          dependencies << Dependency.new(
            platform: platform_name,
            name: name,
            requirement: revision,
            type: "runtime",
            source: options.fetch(:filename, nil)
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_go_mod(file_contents, options: {})
        categorized_deps = parse_go_mod_categorized_deps(file_contents, options.fetch(:filename, nil))

        dependencies = categorized_deps["require"]
          .map do |dep|
            # NOTE: A "replace" directive doesn't add the dep to the module graph unless the original dep is also in a "require" directive,
            # so we need to track down replacements here and use those instead of the originals, if present.
            #
            # NOTE: The "replace" directive doesn't actually change the version reported from Go (e.g. "go mod graph"), it only changes
            # the *source code*. So by replacing the deps here, we're giving more honest results than you'd get when asking go
            # about the versions used.
            replacements = categorized_deps["replace"]
              .select do |replacement_dep|
                replacement_dep.original_name == dep.name
              end
            replaced_dep = replacements.find { |replacement_dep| replacement_dep.original_requirement == dep.requirement } ||
                           replacements.find { |replacement_dep| replacement_dep.original_requirement.nil? || replacement_dep.original_requirement == "*" }

            replaced_dep || dep
          end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_go_mod_categorized_deps(file_contents, source)
        current_multiline_category = nil
        # docs: https://go.dev/ref/mod#go-mod-file-require
        categorized_deps = {
          "require" => [],
          "exclude" => [], # these deps are not necessarily used by the module
          "replace" => [], # these deps are not necessarily used by the module
          "retract" => [], # TODO: these are not parsed correctly right now, but they shouldn't be returned in list of deps anyway.
        }
        file_contents
          .lines
          .map(&:strip)
          .grep_v(/^#{GOMOD_COMMENT_REGEXP}/) # ignore comment lines
          .each do |line|
            next if line.match?(GOMOD_EMPTY_BLOCK_REGEXP)

            if line.match(GOMOD_MULTILINE_END_REGEXP) # detect the end of a multiline
              current_multiline_category = nil
            elsif (match = line.match(GOMOD_MULTILINE_START_REGEXP)) # or, detect the start of a multiline
              current_multiline_category = match[1]
            elsif (match = line.match(GOMOD_SINGLELINE_DEP_REGEXP)) # or, detect a singleline dep
              categorized_deps[match[:category]] << go_mod_category_relative_dep(category: match[:category], line: line, match: match, source: source)
            elsif current_multiline_category && (match = line.match(GOMOD_MULTILINE_DEP_REGEXP)) # otherwise, parse the multiline dep
              categorized_deps[current_multiline_category] << go_mod_category_relative_dep(category: current_multiline_category, line: line, match: match, source: source)
            end
          end
        categorized_deps
      end

      def self.parse_go_sum(file_contents, options: {})
        deps = []
        file_contents.lines.map(&:strip).each do |line|
          next unless (match = line.match(GOSUM_REGEXP))

          deps << Dependency.new(
            name: match[1].strip,
            requirement: match[2].strip.split("/").first,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name,
            integrity: match[3].strip
          )
        end
        # Dedupe by name+requirement, keeping the first occurrence (h1 hash, not go.mod hash)
        dependencies = deps.uniq { |d| [d.name, d.requirement] }
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_go_resolved(file_contents, options: {})
        dependencies = JSON.parse(file_contents)
          .reject { |dep| dep["Main"] == "true" }
          .map do |dep|
            if dep["Replace"].is_a?(String) && dep["Replace"] != "<nil>" && dep["Replace"] != ""
              # NOTE: The "replace" directive doesn't actually change the version reported from Go (e.g. "go mod graph"), it only changes
              # the *source code*. So by replacing the deps here, we're giving more honest results than you'd get when asking go
              # about the versions used.
              name, requirement = dep["Replace"].split(" ", 2)
              requirement = "*" if requirement.to_s.strip == ""
              Dependency.new(
                platform: platform_name, name: name, requirement: requirement, original_name: dep["Path"], original_requirement: dep["Version"], type: dep.fetch("Scope", "runtime"), source: options.fetch(:filename, nil)
              )
            else
              Dependency.new(
                platform: platform_name, name: dep["Path"], requirement: dep["Version"], type: dep.fetch("Scope", "runtime"), source: options.fetch(:filename, nil)
              )
            end
          end
        ParserResult.new(dependencies: dependencies)
      end

      def self.map_dependencies(manifest, attr_name, dep_attr_name, version_attr_name, type, source = nil)
        manifest.fetch(attr_name, []).map do |dependency|
          Dependency.new(
            platform: platform_name,
            name: dependency[dep_attr_name],
            requirement: dependency[version_attr_name],
            type: type,
            source: source
          )
        end
      end

      def self.decode_go_mod_string(value)
        if value&.start_with?("`") && value.end_with?("`")
          value[1..-2].delete("\r")
        elsif value&.start_with?("\"") && value.end_with?("\"")
          decode_go_mod_quoted_string(value[1..-2])
        else
          value
        end
      end

      def self.decode_go_mod_quoted_string(value)
        escapes = {
          "a" => "\a", "b" => "\b", "f" => "\f", "n" => "\n",
          "r" => "\r", "t" => "\t", "v" => "\v", "\\" => "\\",
          "\"" => "\"", "'" => "'",
        }

        value.gsub(/\\(?:([abfnrtv\\"'])|x([0-9A-Fa-f]{2})|u([0-9A-Fa-f]{4})|U([0-9A-Fa-f]{8})|([0-7]{1,3}))/) do
          match = Regexp.last_match
          if match[1]
            escapes[match[1]]
          elsif match[2]
            match[2].to_i(16).chr
          elsif match[3] || match[4]
            (match[3] || match[4]).to_i(16).chr(Encoding::UTF_8)
          else
            match[5].to_i(8).chr
          end
        end
      end

      def self.scan_go_mod_tokens(value)
        tokens = []
        position = 0
        token_regexp = /\G\s*(?<token>`[^`]*`|"(?:\\.|[^"\\])*"|\S+)/

        while (match = token_regexp.match(value, position))
          tokens << match[:token]
          position = match.end(0)
        end

        tokens
      end

      # Returns our standard-ish dep Hash based on the category of dep matched ("require", "replace", etc.)
      def self.go_mod_category_relative_dep(category:, line:, match:, source: nil)
        name = decode_go_mod_string(match[:name])
        requirement = decode_go_mod_string(match[:requirement])
        case category
        when "replace"
          replacement_dep = line.split(GOMOD_REPLACEMENT_SEPARATOR_REGEXP, 2).last
          replacement_tokens = scan_go_mod_tokens(replacement_dep)
          Dependency.new(
            platform: platform_name,
            original_name: name,
            original_requirement: requirement,
            name: decode_go_mod_string(replacement_tokens[0]),
            requirement: decode_go_mod_string(replacement_tokens[1]&.start_with?("//") ? nil : replacement_tokens[1]),
            type: "runtime",
            direct: !match[:indirect],
            source: source
          )
        when "retract"
          Dependency.new(
            platform: platform_name,
            name: name,
            requirement: requirement,
            type: "runtime",
            deprecated: true,
            direct: !match[:indirect],
            source: source
          )
        else
          Dependency.new(
            platform: platform_name,
            name: name,
            requirement: requirement,
            type: "runtime",
            direct: !match[:indirect],
            source: source
          )
        end
      end
    end
  end
end
