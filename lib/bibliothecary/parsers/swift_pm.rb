require "json"

module Bibliothecary
  module Parsers
    class SwiftPM
      include Bibliothecary::Analyser

      # Matches .Package(url: "...", majorVersion: X, minor: Y)
      # Also matches .package(url: "...", from: "X.Y.Z") (Swift 4+)
      PACKAGE_REGEXP_LEGACY = /\.Package\s*\(\s*url:\s*"([^"]+)"[^)]*majorVersion:\s*(\d+)[^)]*minor:\s*(\d+)/
      ARGUMENT_SPACE = %r{\s*(?:/\*(?:[^*]|\*(?!/))*\*/\s*)*}
      URL_PACKAGE = /\.package\s*\(\s*(?:name:\s*"[^"]+",\s*)?url:\s*"([^"]+)"#{ARGUMENT_SPACE},#{ARGUMENT_SPACE}/i
      PACKAGE_REGEXP_FROM = /#{URL_PACKAGE}(?:\.upToNext(Major|Minor)\s*\(#{ARGUMENT_SPACE})?from:\s*"(\d+\.\d+\.\d+(?:[-+][a-zA-Z0-9.+-]+)?)"/
      PACKAGE_REGEXP_EXACT = /#{URL_PACKAGE}(?:\.exact\s*\(|exact:)\s*"([^"]+)"/
      PACKAGE_REGEXP_RANGE = /#{URL_PACKAGE}"([^"]+)"\s*(\.\.<|\.\.\.)\s*"([^"]+)"/

      def self.file_patterns
        ["Package.swift", "Package.resolved"]
      end

      def self.mapping
        {
          match_filename("Package.swift", case_insensitive: true) => {
            kind: "manifest",
            parser: :parse_package_swift,
            related_to: ["lockfile"],
          },
          match_filename("Package.resolved", case_insensitive: true) => {
            kind: "lockfile",
            parser: :parse_package_resolved,
            related_to: ["manifest"],
          },
        }
      end


      def self.parse_package_swift(file_contents, options: {})
        source = options.fetch(:filename, "Package.swift")
        deps = []

        # Remove comments (but not :// in URLs)
        content = file_contents.gsub(%r{(?<!:)//.*$}, "")

        # Legacy format: .Package(url: "...", majorVersion: X, minor: Y)
        content.scan(PACKAGE_REGEXP_LEGACY) do |url, major, minor|
          name = url.gsub(%r{^https?://}, "").gsub(/\.git$/, "")
          # Match the remote parser format: lowerBound - upperBound
          lower = "#{major}.#{minor}.0"
          upper = "#{major}.#{minor}.9223372036854775807"
          deps << Dependency.new(
            platform: platform_name,
            name: name,
            requirement: "#{lower} - #{upper}",
            type: "runtime",
            source: source
          )
        end

        # Swift 4+ format: .package(url: "...", from: "X.Y.Z")
        content.scan(PACKAGE_REGEXP_FROM) do |url, increment, version|
          major, minor = version.split(".", 3).map(&:to_i)
          upper = increment == "Minor" ? "#{major}.#{minor + 1}.0" : "#{major + 1}.0.0"
          name = url.gsub(%r{^https?://}, "").gsub(/\.git$/, "")
          deps << Dependency.new(
            platform: platform_name,
            name: name,
            requirement: ">= #{version}, < #{upper}",
            type: "runtime",
            source: source
          )
        end

        # Swift 4+ exact version: .package(url: "...", .exact("X.Y.Z"))
        content.scan(PACKAGE_REGEXP_EXACT) do |url, version|
          name = url.gsub(%r{^https?://}, "").gsub(/\.git$/, "")
          deps << Dependency.new(
            platform: platform_name,
            name: name,
            requirement: "= #{version}",
            type: "runtime",
            source: source
          )
        end

        # Swift 4+ range: .package(url: "...", "1.0.0"..<"2.0.0")
        content.scan(PACKAGE_REGEXP_RANGE) do |url, lower, operator, upper|
          bound = operator == "..<" ? "<" : "<="
          name = url.gsub(%r{^https?://}, "").gsub(/\.git$/, "")
          deps << Dependency.new(
            platform: platform_name,
            name: name,
            requirement: ">= #{lower}, #{bound} #{upper}",
            type: "runtime",
            source: source
          )
        end

        ParserResult.new(dependencies: deps)
      end

      def self.parse_package_resolved(file_contents, options: {})
        source = options.fetch(:filename, "Package.resolved")
        json = JSON.parse(file_contents)
        deps = if json["version"] == 1
          json["object"]["pins"].map do |dependency|
            name = dependency["repositoryURL"].gsub(%r{^https?://}, "").gsub(/\.git$/, "")
            version = dependency["state"]["version"]
            Dependency.new(
              platform: platform_name,
              name: name,
              requirement: version,
              type: "runtime",
              source: source
            )
          end
        else # version 2+
          json["pins"].map do |dependency|
            version = dependency["state"]["version"]
            Dependency.new(
              platform: platform_name,
              name: resolved_pin_name(dependency),
              requirement: version,
              type: "runtime",
              source: source
            )
          end
        end
        ParserResult.new(dependencies: deps)
      end

      def self.resolved_pin_name(pin)
        location = pin["location"]
        if pin["kind"] == "registry" && location.to_s.empty?
          location = pin["originalLocation"]
          return pin["identity"] if location.to_s.empty?
        end
        location.gsub(%r{^https?://}, "").gsub(/\.git$/, "")
      end
    end
  end
end
