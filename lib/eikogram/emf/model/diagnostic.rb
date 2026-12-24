# frozen_string_literal: true

module Eikogram
  module Emf
    module Model
      class Diagnostic
        TYPE_NAMES = Eikogram::Emf::Emr::Binary::TypeCodes.constants.to_h do |name|
          [Eikogram::Emf::Emr::Binary::TypeCodes.const_get(name), "EMR_#{name}".freeze]
        end.freeze

        # Spec-defined EMF+ types that do not yet have a typed decoder.
        EMF_PLUS_UNSUPPORTED_TYPE_NAMES = {
          0x4005 => "MultiFormatStart", 0x4006 => "MultiFormatSection", 0x4007 => "MultiFormatEnd",
          0x4037 => "StrokeFillPath"
        }.freeze

        # The one typed kind: a record whose type the gem has no decoder for. Such a record is kept verbatim
        # (disposition :preserved_raw); other :preserved_raw diagnostics (a record that failed to parse) have no kind.
        UNSUPPORTED_RECORD = :unsupported_record

        # Where each format enumerates its record types.
        CITATIONS = {
          emf: "MS-EMF 2.1.1 RecordType Enumeration",
          wmf: "MS-WMF 2.1.1.1 RecordType Enumeration",
          emf_plus: "MS-EMFPLUS 2.1.1 RecordType Enumeration"
        }.freeze

        attr_reader :record_index, :record_code, :record_type, :byte_offset, :disposition, :kind, :format

        def initialize(record_index:, record_code:, byte_offset:, disposition:, format: :emf, kind: nil)
          raise ArgumentError, "invalid diagnostic disposition" unless %i[skipped preserved_raw].include?(disposition)
          raise ArgumentError, "invalid diagnostic kind" unless [nil, UNSUPPORTED_RECORD].include?(kind)
          raise ArgumentError, "an unsupported record is preserved_raw" if kind && disposition != :preserved_raw
          unless [record_index, record_code, byte_offset].all? { |value| value.is_a?(Integer) && value >= 0 }
            raise ArgumentError, "diagnostic positions and code must be nonnegative integers"
          end

          @record_index = record_index
          @record_code = record_code
          @record_type = type_name(format, record_code)
          @byte_offset = byte_offset
          @disposition = disposition
          @format = format
          @kind = kind
          freeze
        end

        # Where the spec lists the record types; the citation for an unsupported record.
        def citation
          CITATIONS.fetch(format) if kind == UNSUPPORTED_RECORD
        end

        def unsupported_record?
          kind == UNSUPPORTED_RECORD
        end

        # The positional fields only; kind, format and citation are readers, so existing consumers of the hash are unchanged.
        def to_h
          { record_index: record_index, record_code: record_code, record_type: record_type,
            byte_offset: byte_offset, disposition: disposition }
        end

        def ==(other)
          other.is_a?(self.class) && to_h == other.to_h && kind == other.kind && format == other.format
        end
        alias eql? ==

        def hash
          [to_h, kind, format].hash
        end

        # The WMF record type names, by record function.
        # GLOBAL READ-ONLY: derived from the loaded record classes, so the table
        # is built once, deep-frozen and shared with every Ractor.
        def self.wmf_type_names
          Eikogram::Emf.read_only(self, :WMF_TYPE_NAMES) do
            binary = Eikogram::Emf::Wmf::Binary
            binary::FIXED_RECORDS.merge(
              binary::POINT_ARRAY_RECORDS, binary::STATE_RECORDS, binary::OBJECT_RECORDS,
              Eikogram::Emf::Wmf::PaletteCodec::RECORDS, Eikogram::Emf::Wmf::RegionCodec::RECORDS, Eikogram::Emf::Wmf::BrushCodec::RECORDS,
              Eikogram::Emf::Wmf::BitmapCodec::RECORDS, Eikogram::Emf::Wmf::GeometryCodec::RECORDS, Eikogram::Emf::Wmf::DcEscapeCodec::RECORDS
            ).transform_values { |klass| "META_#{klass.name.split('::').last.upcase}".freeze }
             .merge(0x21 => "META_TEXTOUT", 0x32 => "META_EXTTEXTOUT", 0xFB => "META_CREATEFONTINDIRECT").freeze
          end
        end

        private

        def type_name(format, code)
          case format
          when :emf then TYPE_NAMES.fetch(code) { Kernel.format("UNKNOWN(0x%08X)", code).freeze }
          when :wmf then wmf_type_name(code)
          when :emf_plus then emf_plus_type_name(code)
          else raise ArgumentError, "invalid diagnostic format"
          end
        end

        def wmf_type_name(code)
          return "META_EOF" if code.zero?

          self.class.wmf_type_names.fetch(code & 0xFF) { Kernel.format("WMF_UNKNOWN(0x%04X)", code).freeze }
        end

        def emf_plus_type_name(code)
          klass = Eikogram::Emf::EmfPlus::Records.registry[code]
          name = klass.name.split("::").last if klass
          name ||= EMF_PLUS_UNSUPPORTED_TYPE_NAMES[code]
          (name ? "EmfPlus#{name}" : Kernel.format("EMFPLUS_UNKNOWN(0x%04X)", code)).freeze
        end
      end
    end
  end
end
