# frozen_string_literal: true

module Eikogram
  module Emf
    class Capability
      # What one metafile loses when converted to a target, record by record, from
      # the capability ledger.
      #
      #   report = Eikogram::Emf::Capability::Report.call(Eikogram::Emf.parse_file(path), target: :svg)
      #   report.totals # => {"dropped" => 1, "approximate" => 11, "full" => 0, "unknown" => 0}
      #   JSON.generate(report.to_h)
      #
      # Entries keep file order within each layer: the EMF header (offset 0) and the
      # EMR records, or the WMF headers (PlaceableHeader at 0 when present, then
      # Header) and WMF records, then the EMF+ records of an EMF+ file. `format` is the ledger
      # group ("wmf", "emf" or "emf_plus"); `offset` is the record's absolute file
      # offset (nil for an EMF+ record of a hand-built metafile). A record the
      # ledger does not list has status "unknown" and reason UNLISTED; it never
      # raises. Entries, totals and the report are frozen.
      #
      # #to_h has a stable key order for JSON output:
      #   target, format, totals, entries
      # totals keys follow STATUSES (zero counts included); each entry is
      #   format, record, offset, status, reason, source
      # where source is nil unless the ledger cites one.
      class Report
        UNKNOWN = "unknown"
        STATUSES = [*Capability::STATUSES, UNKNOWN].freeze
        UNLISTED = "The capability ledger has no entry for this record."
        # EMR_COMMENT type, size, data size and the "EMF+" identifier precede the EMF+ records.
        EMF_PLUS_DATA = 16

        Entry = Struct.new(:format, :record, :offset, :status, :reason, :source, keyword_init: true)

        def self.call(metafile, target:, ledger: Capability.default)
          new(metafile, target.to_s, ledger)
        end

        attr_reader :target, :format, :entries, :totals

        def initialize(metafile, target, ledger)
          raise ArgumentError, "unknown target #{target.inspect}; expected #{TARGETS.join(' or ')}" unless TARGETS.include?(target)

          @target = target.dup.freeze
          @format = metafile.format.to_s.freeze
          @entries = walk(metafile).map { |group, name, offset| entry(ledger, group, name, offset) }.freeze
          @totals = STATUSES.to_h { |status| [status, 0] }
          @entries.each { |item| @totals[item.status] += 1 }
          @totals.freeze
          freeze
        end
        private_class_method :new

        def to_h
          { target: target, format: format, totals: totals.dup, entries: entries.map(&:to_h) }
        end

        private

        def walk(metafile)
          if metafile.format == :wmf
            return wmf_headers(metafile.header) + metafile.records.map { |record| ["wmf", short_name(record), record.offset] }
          end

          [["emf", "Header", 0]] +
            metafile.records.map { |record| ["emf", emr_name(record), record.offset] } +
            emf_plus(metafile.emf_plus_stream)
        end

        # The optional placeable header comes first; the standard header follows it.
        def wmf_headers(header)
          return [["wmf", "Header", 0]] unless header.placeable

          [["wmf", "PlaceableHeader", 0], ["wmf", "Header", Wmf::Binary::PLACEABLE_BYTES]]
        end

        # Recovery keeps a record's original type ID even when its wire is Raw.
        def emr_name(record)
          records = Emr::Binary::Records
          return "Raw" if record.respond_to?(:wire_class) && record.wire_class <= records::Raw

          records::TYPE_TO_NAME.fetch(record.type_id, :Raw).to_s
        end

        def emf_plus(stream)
          return [] unless stream

          stream.records.map do |handle|
            offset = handle.comment_offset && (handle.comment_offset + EMF_PLUS_DATA + handle.offset)
            ["emf_plus", short_name(handle.record), offset]
          end
        end

        def short_name(record)
          record.class.name.split("::").last
        end

        def entry(ledger, group, name, offset)
          result = ledger.lookup(group, name, target) || { "status" => UNKNOWN, "reason" => UNLISTED }
          Entry.new(format: group, record: -name, offset: offset, status: result["status"],
                    reason: result["reason"], source: result["source"]).freeze
        end
      end
    end
  end
end
