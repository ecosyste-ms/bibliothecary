# frozen_string_literal: true

require "json"
require "set"

module Bibliothecary
  module Parsers
    class NPM
      include Bibliothecary::Analyser

      # Max depth to recurse into the "dependencies" property of package-lock.json
      PACKAGE_LOCK_JSON_MAX_DEPTH = 10

      def self.file_patterns
        ["package.json", "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "pnpm-workspace.yaml", "bun.lock", "npm-ls.json"]
      end

      def self.mapping
        {
          match_filename("package.json") => {
            kind: "manifest",
            parser: :parse_manifest,
          },
          match_filename("yarn.lock") => {
            kind: "lockfile",
            parser: :parse_yarn_lock,
          },
          match_filename("package-lock.json") => {
            kind: "lockfile",
            parser: :parse_package_lock,
          },
          match_filename("pnpm-lock.yaml") => {
            kind: "lockfile",
            parser: :parse_pnpm_lock,
          },
          match_filename("pnpm-workspace.yaml") => {
            kind: "manifest",
            parser: :parse_pnpm_workspace,
            related_to: ["lockfile"],
          },
          match_filename("npm-ls.json") => {
            kind: "lockfile",
            parser: :parse_ls,
          },
          match_filename("npm-shrinkwrap.json") => {
            kind: "lockfile",
            parser: :parse_shrinkwrap,
          },
          match_filename("bun.lock") => {
            kind: "lockfile",
            parser: :parse_bun_lock,
          },
        }
      end


      def self.parse_package_lock(file_contents, options: {})
        manifest = JSON.parse(file_contents)
        # https://docs.npmjs.com/cli/v9/configuring-npm/package-lock-json#lockfileversion
        dependencies = if manifest["lockfileVersion"].to_i <= 1
                         # lockfileVersion 1 uses the "dependencies" object
                         parse_package_lock_v1(manifest, options.fetch(:filename, nil))
                       else
                         # lockfileVersion 2 has backwards-compatability by including both "packages" and the legacy "dependencies" object
                         # lockfileVersion 3 has no backwards-compatibility and only includes the "packages" object
                         parse_package_lock_v2(manifest, options.fetch(:filename, nil))
                       end
        ParserResult.new(dependencies: dependencies)
      end

      class << self
        # "package-lock.json" and "npm-shrinkwrap.json" have same format, so use same parsing logic
        alias parse_shrinkwrap parse_package_lock
      end

      def self.parse_package_lock_v1(manifest, source = nil)
        parse_package_lock_deps_recursively(manifest.fetch("dependencies", []), source)
      end

      def self.parse_package_lock_v2(manifest, source = nil)
        # "packages" is a flat object where each key is the installed location of the dep, e.g. node_modules/foo/node_modules/bar.
        manifest
          .fetch("packages")
          # there are a couple of scenarios where a package's name won't start with node_modules
          #   1. name == "", this is the lockfile's package itself
          #   2. when a package is a local path dependency, it will appear in package-lock.json twice.
          #      * One occurrence has the node_modules/ prefix in the name (which we keep)
          #      * The other occurrence's name is the path to the local dependency (which has less information, and is duplicative, so we discard)
          .select { |name, _dep| name.start_with?("node_modules") }
          .map do |name, dep|
            # check if the name property is available and differs from the node modules location
            # this indicates that the package has been aliased
            node_module_name = name.split("node_modules/").last
            name_property = dep["name"]
            if !name_property.nil? && node_module_name != name_property
              name = name_property
              original_name = node_module_name
            else
              name = node_module_name
            end

            Dependency.new(
              name: name,
              original_name: original_name,
              requirement: dep["version"],
              original_requirement: original_name.nil? ? nil : dep["version"],
              type: dep.fetch("dev", false) || dep.fetch("devOptional", false) ? "development" : "runtime",
              local: dep.fetch("link", false),
              source: source,
              platform: platform_name,
              integrity: dep["integrity"]
            )
          end
      end

      def self.parse_package_lock_deps_recursively(dependencies, source = nil, depth = 1)
        dependencies.flat_map do |name, requirement|
          type = requirement.fetch("dev", false) ? "development" : "runtime"
          # use the requested ref when it is an exact version tag, otherwise the installed commit
          version = requirement.key?("from") ? requirement["from"][/#(?:semver:)?v?(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.+-]+)?)\z/, 1] : nil
          version ||= requirement["version"].split("#").last
          child_dependencies = if depth >= PACKAGE_LOCK_JSON_MAX_DEPTH
                                 []
                               else
                                 parse_package_lock_deps_recursively(requirement.fetch("dependencies", []), source, depth + 1)
                               end

          [Dependency.new(
            name: name,
            requirement: version,
            type: type,
            source: source,
            platform: platform_name,
            integrity: requirement["integrity"]
          )] + child_dependencies
        end
      end

      def self.parse_npm_alias(name, requirement)
        return [name, requirement, nil] unless requirement.start_with?("npm:")

        aliased_requirement = requirement.delete_prefix("npm:")
        package_name, _, version = aliased_requirement.rpartition("@")
        if package_name.empty?
          [aliased_requirement, "*", name]
        else
          [package_name, version, name]
        end
      end

      def self.parse_manifest(file_contents, options: {})
        # on ruby 3.2 we suddenly get this JSON error, so detect and return early: "package.json: unexpected token at ''"
        return ParserResult.new(dependencies: []) if file_contents.empty?

        manifest = JSON.parse(file_contents)

        raise "appears to be a lockfile rather than manifest format" if manifest.key?("lockfileVersion")

        groups = {
          "dependencies" => "runtime",
          "devDependencies" => "development",
          "optionalDependencies" => "optional",
          "peerDependencies" => "peer",
        }
        optional = manifest["optionalDependencies"]
        peer_meta = manifest["peerDependenciesMeta"]
        dependencies = groups.flat_map do |group, type|
          entries = manifest[group]
          next [] unless entries.is_a?(Hash)

          entries.filter_map do |key, spec|
            next if key.start_with?("//") || !spec.is_a?(String)
            next if type == "runtime" && optional.is_a?(Hash) && optional[key].is_a?(String)

            name, requirement, original_name = parse_npm_alias(key, spec)
            meta = peer_meta[key] if type == "peer" && peer_meta.is_a?(Hash)
            optional_peer = meta.is_a?(Hash) && meta["optional"] == true
            Dependency.new(
              name: name,
              original_name: original_name,
              requirement: requirement,
              original_requirement: original_name.nil? ? nil : requirement,
              type: type,
              optional: (true if type == "optional" || optional_peer),
              local: requirement.start_with?("file:"),
              source: options.fetch(:filename, nil),
              platform: platform_name
            )
          end
        end

        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_yarn_lock(file_contents, options: {})
        dep_hash = if file_contents.match(/__metadata:/)
                     parse_v2_yarn_lock(file_contents, options.fetch(:filename, nil))
                   else
                     parse_v1_yarn_lock(file_contents, options.fetch(:filename, nil))
                   end

        dependencies = dep_hash.map do |dep|
          Dependency.new(
            name: dep[:name],
            original_name: dep[:original_name],
            requirement: dep[:version],
            original_requirement: dep[:original_requirement],
            type: nil, # yarn.lock doesn't report on the type of dependency
            local: dep[:requirements]&.first&.start_with?("file:"),
            source: options.fetch(:filename, nil),
            platform: platform_name,
            integrity: dep[:integrity]
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      # Returns a hash representation of the deps in yarn.lock, eg:
      # [{
      #   name: "foo",
      #   requirements: [["foo", "^1.0.0"], ["foo", "^1.0.1"]],
      #   version: "1.2.0",
      # }, ...]
      def self.parse_v1_yarn_lock(contents, source = nil)
        deps = []
        # Normalize line endings only if needed
        contents = contents.gsub("\r\n", "\n").gsub("\r", "\n") if contents.include?("\r")

        # Match package blocks: header line(s) ending with ":" followed by version line
        # Header examples: 'package@version:' or '"package@version", "package@version2":'
        contents.scan(/^([^\s#][^\n]*?):\s*\r?\n\s+version "?([^"\n]+)"?/m) do |header, version|
          # Parse requirements from header (remove quotes and trailing colon)
          requirements = header.gsub(/"/, "").split(",").map(&:strip)

          name, alias_name = yarn_strip_npm_protocol(requirements.first)
          name = name.strip.split(/(?<!^)@/).first
          req_versions = requirements.map { |d| d.strip.split(/(?<!^)@/, 2) }

          deps << {
            name: name,
            original_name: alias_name,
            requirements: req_versions.map { |x| x[1] },
            original_requirement: alias_name.nil? ? nil : version,
            version: version,
            source: source,
          }
        end
        deps
      end

      def self.parse_v2_yarn_lock(contents, source = nil)
        deps = []
        # Split into blocks by double newlines or by unquoted key lines
        # Each block starts with "package@npm:req": and continues until the next package
        blocks = contents.split(/\n\n+/)

        blocks.each do |block|
          # Match the package header: "package@npm:...":\n  version: ...
          match = block.match(/^"([^"]+)":\s*\n(.+)/m)
          next unless match

          packages_str = match[1]
          body = match[2]

          version = body[/version:\s*([^\n]+)/, 1]
          checksum = body[/checksum:\s*([^\n]+)/, 1]

          # Skip workspace/local packages and patches
          next if version&.include?("use.local") && packages_str.include?("workspace")
          next if packages_str.include?("@patch:")

          packages = packages_str.split(", ")
          # use first requirement's name, assuming that deps will always resolve from deps of the same name
          name, alias_name = yarn_strip_npm_protocol(packages.first.rpartition("@").first)
          requirements = packages.map { |p| p.rpartition("@").last.gsub(/^.*:/, "") }

          deps << {
            name: name,
            original_name: alias_name,
            requirements: requirements,
            original_requirement: alias_name.nil? ? nil : version.to_s,
            version: version.to_s,
            source: source,
            integrity: checksum,
          }
        end
        deps
      end

      def self.pnpm_package(key, details, format)
        key = key.delete_prefix("/")
        return if key.start_with?("file:", "link:", "workspace:")

        # Older lockfiles prefix non-default registry keys with the host.
        if format < 9 && key.match?(%r{[/@]\d+\.\d+\.\d+})
          key = key.sub(%r{\A(?:[\w-]+(?:\.[\w-]+)+|localhost)(?::\d+)?/}, "")
        end
        if format == 5
          name, _, version = key.rpartition("/")
          version = version.partition("_").first
        else
          name, version = key.split(/(?<!^)@/, 2)
          version = version&.partition("(")&.first
        end
        return if version&.start_with?("file:", "link:", "workspace:")

        # Hosted packages can use a repository URL instead of a registry key.
        if !name&.match?(%r{\A(?:@[^/]+/)?[^/@:]+\z}) || version.to_s.empty?
          name = details["name"]
          version = details["version"]
        elsif version.include?("/") && details["version"]
          name = details["name"] || name
          version = details["version"]
        end
        [name, version] unless name.to_s.empty? || version.to_s.empty?
      end

      def self.parse_v5_pnpm_lock(lock, source = nil)
        parse_legacy_pnpm_lock(lock, source, 5)
      end

      def self.parse_v6_pnpm_lock(lock, source = nil)
        parse_legacy_pnpm_lock(lock, source, 6)
      end

      def self.pnpm_reference(name, entry, packages, format)
        ref = entry.is_a?(Hash) ? entry["version"] : entry
        key = case format
              when 5 then "/#{name}/#{ref}"
              when 6 then "/#{name}@#{ref}"
              else "#{name}@#{ref}"
              end
        return key if packages.key?(key)

        ref if packages.key?(ref)
      end

      def self.pnpm_imports(lock, packages, format)
        requests = {}
        importers = lock.fetch("importers", {}).values
        importers << lock if format < 9
        importers.each do |importer|
          %w[dependencies devDependencies optionalDependencies].each do |group|
            importer.fetch(group, {}).each do |name, entry|
              key = pnpm_reference(name, entry, packages, format)
              next unless key

              yield key, group if block_given?
              (requests[key] ||= []) << name
            end
          end
        end
        requests
      end

      def self.parse_legacy_pnpm_lock(lock, source, format)
        packages = lock.fetch("packages", {})
        requests = pnpm_imports(lock, packages, format)
        packages.filter_map do |key, details|
          name, version = pnpm_package(key, details, format)
          next unless name

          original_name = requests[key]&.find { |requested| requested != name }
          Dependency.new(
            name: name,
            requirement: version,
            original_name: original_name,
            original_requirement: original_name && version,
            type: details["dev"] ? "development" : "runtime",
            source: source,
            platform: platform_name,
            integrity: details.dig("resolution", "integrity")
          )
        end
      end

      def self.pnpm_reachable(roots, snapshots)
        seen = Set.new
        until roots.empty?
          key = roots.pop
          next unless seen.add?(key)

          %w[dependencies optionalDependencies].each do |group|
            snapshots[key].fetch(group, {}).each do |name, entry|
              child = pnpm_reference(name, entry, snapshots, 9)
              roots << child if child
            end
          end
        end
        seen
      end

      def self.parse_v9_pnpm_lock(lock, source = nil)
        packages = lock.fetch("packages", {})
        snapshots = lock.fetch("snapshots", packages)
        runtime = []
        development = []
        requests = pnpm_imports(lock, snapshots, 9) do |key, group|
          roots = group == "devDependencies" ? development : runtime
          roots << key
        end

        # Keep peer contexts distinct until every workspace's runtime paths are known.
        dev_only = pnpm_reachable(development, snapshots) - pnpm_reachable(runtime, snapshots)
        snapshots.filter_map do |key, details|
          metadata = packages.fetch(key.partition("(").first, details)
          name, version = pnpm_package(key, metadata, 9)
          next unless name

          # A shared snapshot has only one original_name across all importers.
          names = requests[key]&.uniq
          original_name = names.first if names&.one? && names.first != name
          Dependency.new(
            name: name,
            requirement: version,
            original_name: original_name,
            original_requirement: original_name && version,
            type: dev_only.include?(key) ? "development" : "runtime",
            source: source,
            platform: platform_name,
            integrity: metadata.dig("resolution", "integrity")
          )
        end
      end

      def self.parse_pnpm_lock(contents, options: {})
        parsed = YAML.load(contents)
        lockfile_version = parsed["lockfileVersion"].to_i

        dependencies = case lockfile_version
                       when 5
                         parse_v5_pnpm_lock(parsed, options[:filename])
                       when 6
                         parse_v6_pnpm_lock(parsed, options[:filename])
                       else
                         parse_v9_pnpm_lock(parsed, options[:filename])
                       end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_pnpm_workspace(contents, options: {})
        parsed = YAML.load(contents)
        source = options.fetch(:filename, nil)

        dependencies = []

        # Parse the default catalog (pnpm 9+)
        if parsed["catalog"].is_a?(Hash)
          parsed["catalog"].each do |name, requirement|
            dependencies << Dependency.new(
              name: name,
              requirement: requirement,
              type: "runtime",
              source: source,
              platform: platform_name
            )
          end
        end

        # Parse named catalogs (pnpm 9+)
        if parsed["catalogs"].is_a?(Hash)
          parsed["catalogs"].each do |_catalog_name, catalog_deps|
            next unless catalog_deps.is_a?(Hash)

            catalog_deps.each do |name, requirement|
              dependencies << Dependency.new(
                name: name,
                requirement: requirement,
                type: "runtime",
                source: source,
                platform: platform_name
              )
            end
          end
        end

        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_ls(file_contents, options: {})
        manifest = JSON.parse(file_contents)

        dependencies = transform_tree_to_array(manifest.fetch("dependencies", {}), options.fetch(:filename, nil))
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_bun_lock(file_contents, options: {})
        # The stdlib JSON gem 2.8+ supports trailing commas.
        # The Oj gem does not support them as of writing, and will override
        # JSON.parse() if Oj.mimic_json/optimize_rails has been called. Luckily
        # JSON.parser is not overridden by Oj, so use it to call parse directly.
        manifest = JSON.parser.parse(file_contents, allow_trailing_comma: true)
        source = options.fetch(:filename, nil)

        dev_deps = manifest.dig("workspaces", "", "devDependencies")&.keys&.to_set

        dependencies = manifest.fetch("packages", []).map do |name, info|
          info_name, _, version = info.first.rpartition("@")
          is_local = version&.start_with?("file:")
          is_alias = info_name != name

          Dependency.new(
            name: info_name,
            original_name: is_alias ? name : nil,
            requirement: version,
            original_requirement: is_alias ? version : nil,
            type: dev_deps&.include?(name) ? "development" : "runtime",
            local: is_local,
            source: source,
            platform: platform_name,
            integrity: info[3]
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.lockfile_preference_order(file_infos)
        files = file_infos.each_with_object({}) do |file_info, obj|
          obj[File.basename(file_info.full_path)] = file_info
        end

        if files["npm-shrinkwrap.json"]
          [files["npm-shrinkwrap.json"]] + files.values.reject { |fi| File.basename(fi.full_path) == "npm-shrinkwrap.json" }
        else
          files.values
        end
      end

      private_class_method def self.transform_tree_to_array(deps_by_name, source = nil)
        deps_by_name.map do |name, metadata|
          [
            Dependency.new(
              name: name,
              requirement: metadata["version"],
              type: "runtime",
              source: source,
              platform: platform_name
            ),
          ] + transform_tree_to_array(metadata.fetch("dependencies", {}), source)
        end.flatten(1)
      end

      # Yarn package names can be aliased by using the NPM protocol. If a package name includes
      # the NPM protocol then the name following the @npm: protocol identifier is the name of the
      # actual package being imported into the project under a different alias.
      # https://classic.yarnpkg.com/lang/en/docs/cli/add/#toc-yarn-add-alias
      private_class_method def self.yarn_strip_npm_protocol(dep_name)
        if dep_name.include?("@npm:")
          partitions = dep_name.rpartition("@npm:")
          alias_name = partitions.first
          dep_name = partitions.last
        end

        [dep_name, alias_name]
      end
    end
  end
end
