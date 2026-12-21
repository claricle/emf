# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # Builds the Metafile#emf_plus_stream source for a native-backed metafile.
      # The snapshot loader is resolved at parse time; Native::EmfPlusStream loads
      # lazily. A reload rebuilds from the current comment bytes, not the original
      # input.
      module EmfPlusSource
        module_function

        def call(input)
          loader = magnus_loader
          library = loader ? nil : native_library
          lambda do |metafile, reload|
            require_relative "emf_plus_stream"
            EmfPlusStream.from_metafile(metafile, bytes: reload ? nil : input, library: library, loader: loader)
          end
        end

        # The EMF+ snapshot is served by whichever native lane is in place, in the
        # order Eikogram::Emf::Native.backend prefers them: the in-gem engine, else the
        # platform library the Fiddle lane dlopens. With neither there is no
        # snapshot and EmfPlusStream.from_metafile answers nil, so the stream keeps
        # Ruby's own framer — its documented fallback for an unavailable lane.
        def magnus_loader
          MagnusLoader.new(Engine.resolve)
        rescue Unavailable
          nil
        end

        def native_library
          require_relative "library_path"
          LibraryPath.new.call
        rescue Unavailable
          nil
        end
      end
    end
  end
end
