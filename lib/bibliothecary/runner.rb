# frozen_string_literal: true

require "set"

module Bibliothecary
  # A class that allows bibliothecary to run with multiple configurations at once, rather than with one global.
  # A runner is created every time a file is targeted to be parsed. Don't call
  # parse methods directory! Use a Runner.
  class Runner
    def initialize(configuration, parser_options: {})
      @configuration = configuration
      @options = {
        cache: {},
      }.merge(parser_options)
    end

    def analyse(path, ignore_unparseable_files: true)
      info_list = load_file_info_list(path, ignore_unparseable_files: ignore_unparseable_files)
      analyse_file_infos(info_list)
    end
    alias analyze analyse

    def analyse_entries(entries, ignore_unparseable_files: true)
      files = {}
      prefixes = ignored_dirs.map { |dir| "#{dir}/" }
      entries.each do |path, loader|
        unless normalized_entry_path?(path)
          raise ArgumentError, "expected a normalized repository-relative file path"
        end
        next if ignored_dirs.include?(".") || path.start_with?(*prefixes) || ignored_input?(path)
        raise ArgumentError, "expected a callable content reader" unless loader.respond_to?(:call)

        info = FileInfo.new(nil, path, relative_path: path, contents_loader: loader)
        managers = applicable_package_managers(info)
        if managers.first.nil?
          files.delete(path)
          files[path] = [FileInfo.new(nil, path)] unless ignore_unparseable_files
          next
        end

        # A streaming reader can only access the current entry.
        info.contents
        files[path] = managers.map do |manager|
          copy = info.dup
          copy.package_manager = manager
          copy
        end
      end

      paths = files.keys.sort_by { |path| path.split("/") }
      analyse_file_infos(paths.flat_map { |path| files.fetch(path) })
    end
    alias analyze_entries analyse_entries

    def normalized_entry_path?(path)
      return false unless path.is_a?(String)
      return false if path.empty? || path.include?("\0") || path.include?("\\") || path.match?(%r{\A[A-Za-z]:/})

      path.split("/", -1).none? { |part| part.empty? || part == "." || part == ".." }
    end

    def analyse_file_infos(info_list)
      # Each package manager needs to see its entire list so it can
      # associate related manifests and lockfiles for example.
      analyses = package_managers.map do |pm|
        matching_infos = info_list.select { |info| info.package_manager == pm }
        pm.analyse_file_info(matching_infos, options: @options)
      end
      analyses = analyses.flatten.compact

      info_list.select { |info| info.package_manager.nil? }.each do |info|
        analyses.push(Bibliothecary::Analyser.create_error_analysis("unknown", info.relative_path, "unknown",
                                                                    "No parser for this file type"))
      end

      analyses
    end

    # deprecated; use load_file_info_list.
    def load_file_list(path)
      load_file_info_list(path).map(&:full_path)
    end

    def applicable_package_managers(info)
      candidates = candidate_package_managers(info.relative_path)
      managers = candidates.select { |pm| pm.match_info?(info) }
      managers.empty? ? [nil] : managers
    end

    def package_managers
      @package_managers ||= Bibliothecary::Parsers.constants
        .map { |c| Bibliothecary::Parsers.const_get(c) }
        .sort_by { |c| c.to_s.downcase }
        .freeze
    end

    # Get candidate package managers for a file path using filename/extension index.
    def candidate_package_managers(path)
      filename = File.basename(path)
      filename_lower = filename.downcase

      # Check exact filename match first (use fetch to avoid default block on frozen hash)
      candidates = filename_index.fetch(filename_lower, nil)
      return candidates if candidates

      # Check extension matches
      extension_index.each do |ext, ext_candidates|
        return ext_candidates if filename_lower.end_with?(ext)
      end

      # FileInfo cleans these paths before matching, which can change the basename.
      return package_managers if filename == "." || filename == ".."

      names, suffixes, custom = @fallback_index ||= build_fallback_index
      return package_managers if names.include?(filename_lower) || filename_lower.end_with?(*suffixes)

      custom
    end

    # Some literal paths and suffixes appear only in mapping.
    def build_fallback_index
      names = Set.new
      suffixes = []
      custom = []
      package_managers.each do |pm|
        pm.mapping_entries.each do |matcher, _|
          if matcher.respond_to?(:filenames)
            matcher.filenames.each { |name| names << File.basename(name).downcase }
          elsif matcher.respond_to?(:suffix)
            suffixes << matcher.suffix.downcase
          else
            custom << pm
          end
        end
      end
      [names.freeze, suffixes.freeze, custom.uniq.freeze].freeze
    end

    # Build an index mapping lowercase filenames to candidate parsers
    def filename_index
      @filename_index ||= build_filename_index
    end

    def path_index
      @path_index ||= build_path_index
    end

    # Build an index mapping lowercase extensions to candidate parsers
    def extension_index
      @extension_index ||= build_extension_index
    end

    def build_filename_index
      index = {}

      package_managers.each do |pm|
        pm.file_patterns.each do |pattern|
          # Extension globs are handled separately. Keep the unqualified name
          # for patterns like requirements*.txt and docker-compose*.yml.
          next if pattern.include?("/") || pattern.start_with?("*.") || pattern.end_with?(".*")

          key = pattern.delete("*").downcase
          index[key] ||= []
          index[key] << pm
        end
      end

      # Deduplicate and freeze
      index.transform_values! { |v| v.uniq.freeze }
      index.freeze
    end

    def filename_prefixes
      @filename_prefixes ||= package_managers.flat_map(&:file_patterns)
        .select { |pattern| pattern.end_with?(".*") && !pattern.include?("/") }
        .map { |pattern| pattern.delete_suffix("*").downcase }.freeze
    end

    def build_path_index
      package_managers.flat_map(&:file_patterns)
        .select { |pattern| pattern.include?("/") && !pattern.include?("*") }
        .map { |path| "/#{path.downcase}" }
        .uniq
        .group_by { |path| File.basename(path) }
        .transform_values(&:freeze)
        .freeze
    end

    def build_extension_index
      index = {}

      package_managers.each do |pm|
        pm.mapping_entries.each do |matcher, _|
          next unless matcher.is_a?(Proc)

          # Extract extensions from the matcher
          extract_extensions_from_matcher(matcher).each do |ext|
            key = ext.downcase
            index[key] ||= []
            index[key] << pm
          end
        end
      end

      # Deduplicate and freeze
      index.transform_values! { |v| v.uniq.freeze }
      index.freeze
    end

    # Keep directory-specific patterns such as nix/sources.json from
    # matching every file called sources.json.
    def manifest_path?(file_path, filename_lower)
      paths = path_index[filename_lower]
      paths && "/#{file_path.downcase}".end_with?(*paths)
    end

    # Try to extract extension patterns from a matcher proc
    def extract_extensions_from_matcher(matcher)
      extensions = []

      # Test common extensions
      common_extensions.each do |ext|
        test_file = "test#{ext}"
        extensions << ext if matcher.call(test_file)
      end

      extensions
    end

    def common_extensions
      @common_extensions ||= %w[
        .gemspec .nuspec .csproj .vbproj .fsproj .cabal .podspec .podspec.json
      ].freeze
    end

    # Parses an array of format [{file_path: "", contents: ""},] to match
    # on both filename matches and on content_match patterns.
    #
    # @return [Array<Bibliothecary::FileInfo>] A list of FileInfo, one for each package manager match for each file
    def load_file_info_list_from_contents(file_path_contents_hash)
      file_list = []

      file_path_contents_hash.each do |file|
        info = FileInfo.new(nil, file[:file_path], file[:contents])

        next if ignored_input?(info.relative_path)

        add_matching_package_managers_for_file_to_list(file_list, info)
      end

      file_list
    end

    def load_file_info_list_from_paths(paths)
      file_list = []

      paths.each do |path|
        info = FileInfo.new(nil, path)

        next if ignored_input?(info.relative_path)

        add_matching_package_managers_for_file_to_list(file_list, info)
      end

      file_list
    end

    def load_file_info_list(path, ignore_unparseable_files: false)
      file_list = []
      root = File.path(path)
      prefix = File.join(root, "")
      folder = Pathname.new(root).cleanpath.to_path
      clean_prefix = folder == "." ? "" : File.join(folder, "")

      Find.find(path) do |subpath|
        # Find appends directory entries to the original root, including any ./ or ../ components.
        relative_path = subpath == root ? ".".dup : subpath.delete_prefix(prefix)

        if FileTest.directory?(subpath)
          Find.prune if ignored_dirs.include?(relative_path)
          Find.prune if !ignored_dir_names.empty? && ignored_dir_names.include?(File.basename(relative_path))
          next
        end
        next unless FileTest.file?(subpath)
        next if ignored_files.include?(relative_path)

        full_path = relative_path == "." ? folder.dup : clean_prefix + relative_path
        info = FileInfo.new(folder.dup, full_path, relative_path: relative_path)

        add_matching_package_managers_for_file_to_list(file_list, info, ignore_unparseable_files: ignore_unparseable_files)
      end

      file_list
    end

    # Get a list of files in this path grouped by filename and repeated by package manager.
    #
    # @return [Array<Bibliothecary::RelatedFilesInfo>]
    def find_manifests(path)
      RelatedFilesInfo.create_from_file_infos(load_file_info_list(path, ignore_unparseable_files: true))
    end

    def find_manifests_from_paths(paths)
      RelatedFilesInfo.create_from_file_infos(load_file_info_list_from_paths(paths).reject { |info| info.package_manager.nil? })
    end

    # file_path_contents_hash contains an Array of { file_path, contents }
    def find_manifests_from_contents(file_path_contents_hash)
      RelatedFilesInfo.create_from_file_infos(
        load_file_info_list_from_contents(
          file_path_contents_hash
        ).reject { |info| info.package_manager.nil? }
      )
    end

    # Read a manifest file and extract the list of dependencies from that file.
    def analyse_file(file_path, contents)
      contents = Bibliothecary.utf8_string(contents)

      # Use filename index to quickly find candidate parsers
      candidates = candidate_package_managers(file_path)
      candidates.select { |pm| pm.match?(file_path, contents) }.map do |pm|
        pm.analyse_contents(file_path, contents, options: @options)
      end.flatten.uniq.compact
    end
    alias analyze_file analyse_file

    # this skips manifests sometimes because it doesn't look at file
    # contents and can't establish from only regexes that the thing
    # is a manifest. We exclude rather than include ambiguous filenames
    # because this API is used by libraries.io and we don't want to
    # download all .xml files from GitHub.
    def identify_manifests(file_list)
      ignored_dirs_with_slash = ignored_dirs.map { |d| d.end_with?("/") ? d : "#{d}/" }
      allowed_file_list = file_list.reject do |f|
        ignored_dirs.include?(f) || f.start_with?(*ignored_dirs_with_slash)
      end
      allowed_file_list = allowed_file_list.reject { |f| ignored_input?(f) }

      # Fast path: use filename index directly for known manifest filenames
      # This avoids creating FileInfo objects and calling match? for each file
      manifests = []
      allowed_file_list.each do |file_path|
        filename_lower = File.basename(file_path).downcase

        # Check if this filename is in our index (known manifest)
        if filename_index.key?(filename_lower) || manifest_path?(file_path, filename_lower)
          manifests << file_path
          next
        end

        # Check extension index
        matched = filename_prefixes.any? { |prefix| filename_lower.start_with?(prefix) && filename_lower.size > prefix.size } ||
          extension_index.keys.any? { |ext| filename_lower.end_with?(ext) }
        manifests << file_path if matched
      end
      manifests.sort
    end

    def ignored_dirs
      @configuration.ignored_dirs
    end

    def ignored_dir_names
      @configuration.ignored_dir_names
    end

    def ignored_input?(path)
      return true if ignored_files.include?(path)
      return false if ignored_dir_names.empty?

      path = Pathname.new(path).cleanpath.to_path if path.include?("..")
      File.dirname(path).split("/").any? { |dir| ignored_dir_names.include?(dir) }
    end

    def ignored_files
      @configuration.ignored_files
    end

    private

    # Get the list of all package managers that apply to the file provided
    # as file_info, and, for each one, duplicate file_info and fill in
    # the appropriate package manager.
    def add_matching_package_managers_for_file_to_list(file_list, file_info, ignore_unparseable_files: false)
      applicable_package_managers(file_info).each do |package_manager|
        next if ignore_unparseable_files && package_manager.nil?

        new_file_info = file_info.dup
        new_file_info.package_manager = package_manager

        file_list.push(new_file_info)
      end
    end
  end
end
