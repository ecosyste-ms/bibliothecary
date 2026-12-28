# frozen_string_literal: true

module Bibliothecary
  module Analyser
    module Matchers
      def match_filename(filename, case_insensitive: false)
        filename = filename.downcase if case_insensitive
        suffix = "/#{filename}"
        matcher = lambda do |path|
          path = path.downcase if case_insensitive
          path == filename || path.end_with?(suffix)
        end
        matcher.define_singleton_method(:filenames) { [filename] }
        matcher
      end

      def match_filenames(*filenames)
        suffixes = filenames.map { |name| "/#{name}" }
        matcher = ->(path) { filenames.include?(path) || path.end_with?(*suffixes) }
        matcher.define_singleton_method(:filenames) { filenames }
        matcher
      end

      def match_extension(filename, case_insensitive: false)
        filename = filename.downcase if case_insensitive
        matcher = lambda do |path|
          path = path.downcase if case_insensitive
          path.end_with?(filename)
        end
        matcher.define_singleton_method(:suffix) { filename }
        matcher
      end

      def mapping_entry_match?(matcher, details, info)
        return false unless matcher.call(info.relative_path)
        # we only want to load contents if we don't have them already
        # and there's a content_matcher method to use
        return true if details[:content_matcher].nil?
        # this is the libraries.io case where we won't load all .xml
        # files (for example) just to look at their contents, we'll
        # assume they are not manifests.
        return false if info.contents.nil?

        send(details[:content_matcher], info.contents)
      end

      # this is broken with contents=nil because it can't look at file
      # contents, so skips manifests that are ambiguously a
      # manifest considering only the filename. However, those are
      # the semantics that libraries.io uses since it doesn't have
      # the files locally.
      def match?(filename, contents = nil)
        match_info?(FileInfo.new(nil, filename, contents))
      end

      def match_info?(info)
        first_matching_mapping_details(info).any?
      end

      def mapping_entries
        @mapping_entries ||= mapping.to_a.freeze
      end

      def first_matching_mapping_details(info)
        info.cached_mapping_details(self) do
          entry = mapping_entries.find { |matcher, details| mapping_entry_match?(matcher, details, info) }
          # Keep mutable details local to this file.
          next {} unless entry

          entry.last.transform_values do |value|
            next value.map(&:clone) if value.is_a?(Array)

            value.frozen? ? value : value.dup
          end
        end
      end
    end
  end
end
