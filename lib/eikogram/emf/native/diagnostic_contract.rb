# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # Snapshot recovery kinds are provenance, independently of public error text.
      class DiagnosticContract
        def initialize(snapshot, input)
          @snapshot = snapshot
          @input = input
        end

        def call(metafile)
          diagnostics = (recovery_diagnostics + unknown_type_diagnostics + emf_plus_diagnostics(metafile)).uniq
          return metafile if diagnostics.empty?

          metafile.with_diagnostics(diagnostics.sort_by(&:byte_offset))
        end

        private

        # A framed record whose type has no wire class is kept as Raw, as the Ruby parser does, and reported alike.
        def unknown_type_diagnostics
          known = Emr::Binary::Records::TYPE_TO_NAME
          @snapshot.table.each_slice(5).with_index.filter_map do |entry, index|
            type = entry[3] & Snapshot::TYPE_MASK
            next if known.key?(type)

            Model::Diagnostic.new(record_index: index + 1, record_code: type, byte_offset: entry[1], disposition: :preserved_raw,
                                  kind: Model::Diagnostic::UNSUPPORTED_RECORD)
          end
        end

        def recovery_diagnostics
          return [] if @snapshot.diagnostics.empty?

          offsets = @snapshot.table.each_slice(5).map { |entry| entry[1] }
          @snapshot.diagnostics.flat_map do |kind, has_type, type, _reserved, offset|
            index = offsets.bsearch_index { |candidate| candidate >= offset } || offsets.length
            code = has_type == 1 ? type : @input.unpack1("V", offset: offset) || 0
            if kind == Diagnostics::INVALID_PAYLOAD
              recovered_diagnostics(offset, index + 1, code)
            else
              [Model::Diagnostic.new(record_index: index + 1, record_code: code, byte_offset: offset, disposition: :skipped)]
            end
          end
        end

        def emf_plus_diagnostics(metafile)
          return [] unless metafile.format == :emf_plus

          EmfPlus::Parser.preserved_raw_diagnostics(metafile.records) do |record, index|
            # Use the validated snapshot span so the comment wire stays lazy.
            length = @snapshot.table[(index * 5) + 2]
            next if length < 16

            count, identifier = @input.unpack("V2", offset: record.offset + 8)
            next unless count >= 4 && identifier == Emr::Parser::EMF_PLUS_IDENTIFIER

            @input.byteslice(record.offset + 16, length - 16)
          end
        end

        def recovered_diagnostics(offset, index, code)
          return [] if Hydrator::OPAQUE_BODY_TYPES.include?(code)

          # The diagnostics of a record native could not decode are the Ruby
          # parser's, and it reads BinData wires: a worker Ractor cannot read them.
          Eikogram::Emf.require_main_ractor!("reading the diagnostics of a record the native lane could not decode")

          diagnostics = []
          Emr::Parser.read_record_at(@input, offset, [], diagnostics: diagnostics, record_index: index)
          diagnostics
        end
      end
    end
  end
end
