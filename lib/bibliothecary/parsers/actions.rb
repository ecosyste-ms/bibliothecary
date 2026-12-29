require 'yaml'
require 'date'

module Bibliothecary
  module Parsers
    class Actions
      include Bibliothecary::Analyser

      WORKFLOW_REGEX = %r{\A\.github/workflows/[^/]+\.ya?ml\z}
      MAX_ALIAS_NODES = 100_000
      WORKFLOW_YAML_OPTIONS = if YAML.method(:safe_load).parameters.include?([:key, :parse_symbols])
        { permitted_classes: [Date, Time], parse_symbols: false }
      else
        { permitted_classes: [Date, Time] }
      end.freeze

      def self.file_patterns
        ["action.yml", "action.yaml", ".github/workflows/*.yml", ".github/workflows/*.yaml", ".github/workflows/actions.lock"]
      end

      def self.mapping
        {
          lambda { |p| WORKFLOW_REGEX.match?(p) } => {
            kind: 'manifest',
            parser: :parse_workflow
          },
          match_filenames("action.yml","action.yaml") => {
            kind: 'manifest',
            parser: :parse_manifest,
            can_have_lockfile: false
          },
          match_filename(".github/workflows/actions.lock") => {
            kind: 'lockfile',
            parser: :parse_lock
          },
        }
      end

      def self.parse_lock(file_contents, options: {})
        lock = YAML.safe_load(file_contents)
        pins = lock["workflows"]&.values&.flatten(1)&.to_h { |pin| [pin, true] }
        deps = lock.fetch("dependencies", {}).filter_map do |key, action|
          next unless key.is_a?(String) && action.is_a?(Hash)

          name, ref = key.split("@", 2)
          next if name.to_s.empty? || ref.to_s.empty?

          version = if lock["version"] == "v0.0.1"
                      action["tag"] || action["branch"] || ref.delete_suffix(":" + action["commit"].to_s)
                    else
                      action["ref"] || ref
                    end
          Dependency.new(
            name: name, requirement: version, type: "composite", platform: platform_name,
            integrity: action["commit"], direct: pins&.key?(key), source: options[:filename]
          )
        end
        ParserResult.new(dependencies: deps)
      end

      def self.parse_manifest(file_contents, options: {})
        source = options.fetch(:filename, 'action.yml')
        yaml = YAML.load(file_contents)
        deps = case yaml['runs']['using']
        when /^node/
          [Bibliothecary::Dependency.new(
            platform: platform_name,
            type: 'javascript',
            name: yaml['runs']['main'],
            requirement: yaml['runs']['using'],
            source: source
          )]
        when 'docker'
          [
            parse_requirement(yaml['runs']['image'],'docker', source)
          ]
        when 'composite'
          yaml['runs']['steps'].map { |step|
            parse_requirement(step['uses'],'composite', source)
          }.compact
        else
          []
        end
        Bibliothecary::ParserResult.new(dependencies: deps)
      end

      def self.parse_workflow(file_contents, options: {})
        source = options.fetch(:filename, '.github/workflows/workflow.yml')
        yaml = load_workflow(file_contents)
        return Bibliothecary::ParserResult.new(dependencies: []) if yaml == :empty

        uses_strings = deep_fetch_uses(yaml).uniq
        deps = uses_strings.map do |use|
          parse_requirement(use,'composite', source)
        end + parse_jobs(yaml, source)

        Bibliothecary::ParserResult.new(dependencies: deps)
      end

      def self.load_workflow(contents)
        YAML.safe_load(contents, **WORKFLOW_YAML_OPTIONS, fallback: :empty)
      rescue Psych::AliasesNotEnabled
        # Bound repeated work before walking aliased steps and services.
        expanded_size(Psych.parse(contents), {})
        YAML.safe_load(contents, **WORKFLOW_YAML_OPTIONS, aliases: true)
      end

      def self.expanded_size(node, anchors)
        if node.alias?
          return anchors.fetch(node.anchor) { raise Psych::BadAlias, 'Recursive or unknown alias' }
        end

        anchor = node.anchor if node.respond_to?(:anchor)
        anchors.delete(anchor) if anchor
        size = 1 + Array(node.children).sum { |child| expanded_size(child, anchors) }
        raise Psych::BadAlias, 'Workflow alias expansion too large' if size > MAX_ALIAS_NODES

        # A nested node may have rebound this anchor while we counted its children.
        anchors[anchor] ||= size if anchor
        size
      end

      def self.parse_jobs(yaml, source)
        jobs = yaml.fetch("jobs", [])
        jobs.values.flat_map do |job|
          services = job.fetch("services", [])
          next [] if services.is_a?(String) && services.match?(/\A\s*\$\{\{.*\}\}\s*\z/m)

          services.map do |name,service|
            case service
            when Hash
              service['image']
            when String
              service
            end
          end
        end.select { |image| image.is_a?(String) && !image.strip.empty? && !image.include?('${{') }.map do |image|
          name,version = parse_docker_image(image)
          Bibliothecary::Dependency.new(
            platform: platform_name,
            type: 'docker',
            name: name,
            requirement: version || '*',
            source: source
          )
        end
      end

      def self.deep_fetch_uses(yaml)
        case yaml
        when Hash 
          deep_fetch_uses_from_hash(yaml)
        when Array
          yaml.flat_map do |o|
            deep_fetch_uses(o)
          end
        else
          []
        end
      end

      def self.deep_fetch_uses_from_hash(yaml)
        steps = yaml.fetch("steps", [])

        uses_strings =
          if steps.is_a?(Array) && steps.all?(Hash)
            steps.
              map { |step| step.fetch("uses", nil) }.
              select { |use| use.is_a?(String) }
          else
            []
          end

        uses_strings +
          yaml.values.flat_map { |obj| deep_fetch_uses(obj) }
      end

      def self.parse_requirement(requirement,type, source)
        return nil if requirement.nil?
        if requirement =~ /^docker\:\/\//
          name, version = parse_docker_image(requirement.delete_prefix('docker://'))
          name = 'docker://' + name
        elsif requirement =~ /@/
          name,version,_sha = requirement.split('@')
        else
          name = requirement
        end
        Bibliothecary::Dependency.new(
          platform: platform_name,
          type: type,
          name: name,
          requirement: version || '*',
          source: source
        )
      end

      # A registry port also uses ':', so a tag is only a ':' after the last '/'.
      def self.parse_docker_image(image)
        reference, digest = image.split('@', 2)
        tag_index = reference.rindex(':')
        if tag_index && tag_index > (reference.rindex('/') || -1)
          name = reference[0...tag_index]
          tag = reference[(tag_index + 1)..]
        else
          name = reference
        end
        [name, tag || digest]
      end
    end
  end
end
