# frozen_string_literal: true

require "fiddle"

module Eikogram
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
        # The symbols that identify each ABI, probed in this order: a library
        # exporting both is the snapshot one.
        MARKERS = Ractor.make_shareable({ SNAPSHOT => %w[emf_abi_version],
                                          RECORDS => %w[emf_rs_version emf_record_payload] })
        LABELS = { SNAPSHOT => "snapshot ABI", RECORDS => "record ABI" }.freeze

        module_function

        # The ABI of the shared library at `path`, or nil when it is neither.
        def detect(path)
          with_handle(path) do |handle|
            MARKERS.find { |_abi, symbols| symbols.all? { |symbol| exports?(handle, symbol) } }&.first
          end
        end

        # Why `path` speaks neither ABI: the identifying symbols it does not
        # export, one entry per ABI.
        def missing_markers(path)
          with_handle(path) do |handle|
            MARKERS.map do |abi, symbols|
              "missing symbol #{symbols.reject { |symbol| exports?(handle, symbol) }.join(', ')} (#{LABELS.fetch(abi)})"
            end
          end
        end

        def with_handle(path)
          yield Fiddle.dlopen(path)
        rescue Fiddle::DLError => e
          raise Unavailable, "native backend could not load: #{e.message}"
        end

        def exports?(handle, symbol)
          handle[symbol]
          true
        rescue Fiddle::DLError
          false
        end
        private_class_method :with_handle, :exports?
      end
    end
  end
end
