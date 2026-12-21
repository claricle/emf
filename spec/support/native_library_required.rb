# frozen_string_literal: true

# When EMF_TEST_NATIVE_LIBRARY or EMF_TEST_RECORD_ABI_LIBRARY is set (the native CI jobs), an example that would
# skip because the library it names is missing or unloadable fails instead. Unset, skips stay skips so Ruby-only runs
# stay green.
module Eikogram
  module Emf
    module SpecSupport
      module NativeLibraryRequired
        REQUIRED_VARIABLES = %w[EMF_TEST_NATIVE_LIBRARY EMF_TEST_RECORD_ABI_LIBRARY].freeze
        # Messages of the snapshot ABI specs that do not name their variable.
        MISSING = /native library not built|native backend (?:could not load|is not installed)/

        def skip(message = nil)
          REQUIRED_VARIABLES.each do |name|
            next unless ENV.key?(name)
            next unless message.to_s.include?(name) || (name == "EMF_TEST_NATIVE_LIBRARY" && message.to_s.match?(MISSING))

            raise "native library required (#{name}=#{ENV.fetch(name)}) but example would skip: #{message}"
          end

          super
        end
      end
    end
  end
end
