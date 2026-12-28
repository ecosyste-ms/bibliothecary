# frozen_string_literal: true

require "uri"

module Bibliothecary
  module Parsers
    class Git
      include Bibliothecary::Analyser

      def self.file_patterns
        [".gitmodules"]
      end

      def self.mapping
        { match_filename(".gitmodules") => { kind: "manifest", parser: :parse_submodules, can_have_lockfile: false } }
      end

      def self.parse_submodules(contents, options: {})
        sections = []
        current = nil
        contents.gsub(/\\\r?\n/, "").each_line do |line|
          line = line.strip
          if line.start_with?("[")
            current = nil
            if (header = line.match(/\A\[submodule\s+"([^"]+)"\]/i))
              current = { "path" => header[1] }
              sections << current
            end
          elsif current && (pair = line.match(/\A(path|url|branch)\s*=\s*(.*)/i))
            value = config_value(pair[2])
            current[pair[1].downcase] = value unless value.empty?
          end
        end

        dependencies = sections.map do |section|
          remote = remote_name(section["url"].to_s)
          Dependency.new(
            platform: platform_name, name: remote || section["path"],
            requirement: section["branch"], type: "runtime", direct: true,
            local: remote.nil?, source: options[:filename]
          )
        end
        ParserResult.new(dependencies: dependencies)
      end

      def self.config_value(raw)
        quoted = false
        escaped = false
        value = +""
        raw.each_char do |char|
          if escaped
            value << char
            escaped = false
          elsif char == "\\"
            escaped = true
          elsif char == '"'
            quoted = !quoted
          elsif !quoted && (char == ";" || char == "#")
            break
          else
            value << char
          end
        end
        quoted || escaped ? "" : value.rstrip
      end

      def self.remote_name(url)
        if url.include?("://")
          uri = URI.parse(url)
          return unless uri.host && uri.scheme != "file"

          "#{uri.host}#{uri.path}".delete_suffix("/").delete_suffix(".git")
        elsif (match = url.match(/\A(?:[^@\/]+@)?([\w.-]+):([^?#]+)\z/))
          "#{match[1]}/#{match[2]}".delete_suffix("/").delete_suffix(".git")
        end
      rescue URI::InvalidURIError
        nil
      end
    end
  end
end
