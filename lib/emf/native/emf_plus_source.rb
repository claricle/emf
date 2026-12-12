# frozen_string_literal: true

module Emf
  module Native
    # Builds the Metafile#emf_plus_stream source for a native-backed metafile.
    # The library is resolved at parse time; Native::EmfPlusStream loads lazily.
    # A reload rebuilds from the current comment bytes, not the original input.
    module EmfPlusSource
      module_function

      def call(input)
        library = native_library
        lambda do |metafile, reload|
          require_relative "emf_plus_stream"
          EmfPlusStream.from_metafile(metafile, bytes: reload ? nil : input, library: library)
        end
      end

      # The EMF+ snapshot is served by the platform library, whichever lane framed
      # the outer metafile. With only the in-gem engine compiled there is none, and
      # EmfPlusStream.from_metafile then answers nil, so the stream keeps Ruby's own
      # framer — its documented fallback for an unavailable library.
      def native_library
        require_relative "library_path"
        LibraryPath.new.call
      rescue Unavailable
        nil
      end
    end
  end
end
