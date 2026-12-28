# frozen_string_literal: true

require "ox"
require "json"

module Bibliothecary
  module Parsers
    class Nuget
      include Bibliothecary::Analyser

      def self.file_patterns
        ["Project.json", "Project.lock.json", "packages.lock.json", "packages.config", "*.nuspec", "*.csproj", "*.vbproj", "*.fsproj", "Directory.Packages.props", "paket.lock", "project.assets.json", "*.deps.json"]
      end

      def self.mapping
        {
          match_filename("Project.json") => {
            kind: "manifest",
            parser: :parse_project_json,
          },
          match_filename("Project.lock.json") => {
            kind: "lockfile",
            parser: :parse_project_lock_json,
          },
          match_filename("packages.lock.json") => {
            kind: "lockfile",
            parser: :parse_packages_lock_json,
          },
          match_filename("packages.config") => {
            kind: "manifest",
            parser: :parse_packages_config,
          },
          match_extension(".nuspec") => {
            kind: "manifest",
            parser: :parse_nuspec,
          },
          match_filename("Directory.Packages.props") => {
            kind: "manifest",
            parser: :parse_central_packages,
          },
          match_extension(".vbproj") => { kind: "manifest", parser: :parse_csproj },
          match_extension(".fsproj") => { kind: "manifest", parser: :parse_csproj },
          match_extension(".csproj") => {
            kind: "manifest",
            parser: :parse_csproj,
          },
          match_filename("paket.lock") => {
            kind: "lockfile",
            parser: :parse_paket_lock,
          },
          match_filename("project.assets.json") => {
            kind: "lockfile",
            parser: :parse_project_assets_json,
          },
          # .deps.json files end with .deps.json (e.g. myapp.deps.json)
          match_extension(".deps.json") => {
            kind: "lockfile",
            parser: :parse_deps_json,
          },
        }
      end

      def self.parse_project_json(file_contents, options: {})
        manifest = JSON.parse(file_contents)
        dependencies = manifest.fetch("dependencies", {}).map do |name, requirement|
          Dependency.new(
            name: name,
            requirement: requirement,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_project_lock_json(file_contents, options: {})
        manifest = JSON.parse file_contents
        dependencies = manifest.fetch("libraries", []).map do |name, _requirement|
          dep = name.split("/")
          Dependency.new(
            name: dep[0],
            requirement: dep[1],
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_packages_lock_json(file_contents, options: {})
        manifest = JSON.parse file_contents

        # Merge dependencies from all target frameworks, deduping by name.
        # Different frameworks may have different versions of the same package,
        # but we can only report one version per package.
        dependencies = manifest.fetch("dependencies", {}).flat_map do |_framework, deps|
          deps
            .reject { |_name, details| details["type"] == "Project" }
            .map do |name, details|
              Dependency.new(
                name: name,
                requirement: details.fetch("resolved", details.fetch("requested", "*")),
                type: "runtime",
                source: options.fetch(:filename, nil),
                platform: platform_name
              )
            end
        end.uniq(&:name)

        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_packages_config(file_contents, options: {})
        manifest = Ox.parse file_contents
        dependencies = manifest.packages.locate("package").map do |dependency|
          Dependency.new(
            name: dependency.id,
            requirement: (dependency.version if dependency.respond_to? "version"),
            type: dependency.respond_to?("developmentDependency") && dependency.developmentDependency == "true" ? "development" : "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      rescue StandardError
        ParserResult.new(dependencies: [])
      end

      def self.parse_central_packages(file_contents, options: {})
        xml = Ox.parse(file_contents)
        project = xml.locate("Project").first || xml
        dependencies = project.locate("ItemGroup/*").filter_map do |item|
          next unless %w[PackageVersion GlobalPackageReference].include?(item.value)

          name = item[:Include] || item[:Update]
          next if name.to_s.empty?

          Dependency.new(
            name: name,
            requirement: item[:Version] || item.locate("Version").first&.text,
            type: item.value == "GlobalPackageReference" ? "development" : "runtime",
            source: options[:filename],
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_csproj(file_contents, options: {})
        manifest = Ox.parse file_contents

        # The dotnet samples repo has examples with both of these cases, so both need to be handled:
        project = if manifest.locate("Project").any?
                    # 1) If there's an <?xml> tag, we need to pick out the "Project" element
                    manifest.locate("Project").first
                  else
                    # 2) If there's no <?xml> tag, the root element is "Project"
                    manifest
                  end

        packages = project
          .locate("ItemGroup/PackageReference")
          .select { |dep| dep.respond_to? "Include" }
          .map do |dependency|
            requirement = (dependency.Version if dependency.respond_to? "Version")
            if requirement.is_a?(Ox::Element)
              requirement = dependency.nodes.detect { |n| n.value == "Version" }&.text
            end

            type = if (dependency.nodes.first&.nodes&.include?("all") && dependency.nodes.first.value.include?("PrivateAssets")) || dependency.attributes[:PrivateAssets] == "All"
                     "development"
                   else
                     "runtime"
                   end

            Dependency.new(
              name: dependency.Include,
              requirement: requirement,
              type: type,
              source: options.fetch(:filename, nil),
              platform: platform_name
            )
          end

        packages += project
          .locate("ItemGroup/Reference")
          .select { |dep| dep.respond_to? "Include" }
          .map do |dependency|
            vals = *dependency.Include.split(",").map(&:strip)

            # Skip <Reference> dependencies that only have the name value. Reasoning:
            # Builtin assemblies like "System.Web" or "Microsoft.CSharp" can be required from the framework or by
            # downloading via Nuget, and we only want to report on packages that are downloaded from Nuget. We are
            # pretty sure that if they don't have a version in <Reference> then they're likely from the framework
            # itself, which means they won't show up in the lockfile and we want to omit them.
            # Note: if we omit a false positive here it should still show up in the lockfile, and it should be
            # safer guess like this since <Reference> is an older standard.
            # Note: this strategy could also skip on-disk 3rd-party packages with a <HintPath> but no version in <Reference>
            next nil if vals.size == 1

            name = vals.shift
            vals = vals.to_h { |r| r.split("=", 2) }

            Dependency.new(
              name: name,
              requirement: vals["Version"] || "*",
              type: "runtime",
              source: options.fetch(:filename, nil),
              platform: platform_name
            )
          end
          .compact

        dependencies = packages.uniq(&:name)
        ParserResult.new(dependencies: dependencies)
      rescue StandardError
        ParserResult.new(dependencies: [])
      end

      def self.parse_nuspec(file_contents, options: {})
        manifest = Ox.parse file_contents
        dependencies = manifest.package.metadata.dependencies.locate("dependency").map do |dependency|
          Dependency.new(
            name: dependency.id,
            requirement: dependency.attributes[:version],
            type: dependency.respond_to?("developmentDependency") && dependency.developmentDependency == "true" ? "development" : "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        ParserResult.new(dependencies: dependencies)
      rescue StandardError
        ParserResult.new(dependencies: [])
      end

      def self.parse_paket_lock(file_contents, options: {})
        lines = file_contents.split("\n")
        package_version_re = /\s+(?<name>\S+)\s\((?<version>\d+(?:\.\d+)+(?:[-+][0-9A-Za-z.+-]+)?)\)/
        packages = lines.select { |line| package_version_re.match(line) }.map { |line| package_version_re.match(line) }.map do |match|
          Dependency.new(
            name: match[:name].strip,
            requirement: match[:version],
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end
        # a package can appear once per GROUP; the first occurrence is kept
        dependencies = packages.uniq(&:name)
        ParserResult.new(dependencies: dependencies)
      end

      def self.parse_project_assets_json(file_contents, options: {})
        manifest = JSON.parse file_contents

        frameworks = {}
        manifest.fetch("targets", []).each do |framework, deps|
          frameworks[framework] = deps
            .select { |_name, details| details["type"] == "package" }
            .map do |name, _details|
              name_split = name.split("/")
              Dependency.new(
                name: name_split[0],
                requirement: name_split[1],
                type: "runtime",
                source: options.fetch(:filename, nil),
                platform: platform_name
              )
            end
        end

        unless frameworks.empty?
          # we should really return multiple manifests, but bibliothecary doesn't
          # do that yet so at least pick deterministically.

          # Note, frameworks can be empty, so remove empty ones and then return the last sorted item if any
          frameworks.delete_if { |_k, v| v.empty? }
          return ParserResult.new(dependencies: frameworks[frameworks.keys.max]) unless frameworks.empty?
        end
        ParserResult.new(dependencies: [])
      end

      def self.parse_deps_json(file_contents, options: {})
        manifest = JSON.parse(file_contents)
        libraries = manifest.fetch("libraries", {})

        dependencies = libraries.map do |name_version, details|
          # Skip project-type entries (these are the root/main package)
          next if details["type"] == "project"

          # Split name/version format
          parts = name_version.split("/")
          next unless parts.length == 2

          name, version = parts
          next if name.nil? || name.empty? || version.nil? || version.empty?

          Dependency.new(
            name: name,
            requirement: version,
            type: "runtime",
            source: options.fetch(:filename, nil),
            platform: platform_name
          )
        end.compact

        ParserResult.new(dependencies: dependencies)
      end
    end
  end
end
