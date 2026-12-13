# frozen_string_literal: true

require "fiddle"

module Emf
  module Native
    # Which C ABI an installed shared library speaks, told by the symbols it
    # exports. The gem binds two: the snapshot ABI (`emf_abi_version`, which
    # hands over one typed snapshot of a whole document) and the record ABI of
    # the emf-rs workspace (`emf_rs_version`, which frames the records). A
    # library is matched by what it exports, never by its file name or version.
    module Abi
      SNAPSHOT = :snapshot
      RECORDS = :records

      module_function

      # The ABI of the shared library at `path`, or nil when it is neither.
      def detect(path)
        handle = Fiddle.dlopen(path)
        return SNAPSHOT if exports?(handle, "emf_abi_version")
        return RECORDS if exports?(handle, "emf_rs_version") && exports?(handle, "emf_record_payload")

        nil
      rescue Fiddle::DLError => e
        raise Unavailable, "native backend could not load: #{e.message}"
      end

      def exports?(handle, symbol)
        handle[symbol]
        true
      rescue Fiddle::DLError
        false
      end
      private_class_method :exports?
    end
  end
end
