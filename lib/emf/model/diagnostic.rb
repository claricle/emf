# frozen_string_literal: true

module Emf
  module Model
    class Diagnostic
      TYPE_NAMES = Emf::Emr::Binary::TypeCodes.constants.to_h do |name|
        [Emf::Emr::Binary::TypeCodes.const_get(name), "EMR_#{name}".freeze]
      end.freeze

      # Spec-defined EMF+ types that do not yet have a typed decoder.
      EMF_PLUS_UNSUPPORTED_TYPE_NAMES = {
        0x4005 => "MultiFormatStart", 0x4006 => "MultiFormatSection", 0x4007 => "MultiFormatEnd",
        0x4037 => "StrokeFillPath"
      }.freeze

      attr_reader :record_index, :record_code, :record_type, :byte_offset, :disposition

      def initialize(record_index:, record_code:, byte_offset:, disposition:, format: :emf)
        raise ArgumentError, "invalid diagnostic disposition" unless %i[skipped preserved_raw].include?(disposition)
        unless [record_index, record_code, byte_offset].all? { |value| value.is_a?(Integer) && value >= 0 }
          raise ArgumentError, "diagnostic positions and code must be nonnegative integers"
        end

        @record_index = record_index
        @record_code = record_code
        @record_type = type_name(format, record_code)
        @byte_offset = byte_offset
        @disposition = disposition
        freeze
      end

      def to_h
        { record_index: record_index, record_code: record_code, record_type: record_type,
          byte_offset: byte_offset, disposition: disposition }
      end

      def ==(other)
        other.is_a?(self.class) && to_h == other.to_h
      end
      alias eql? ==

      def hash
        to_h.hash
      end

      def self.wmf_type_names
        binary = Emf::Wmf::Binary
        @wmf_type_names ||= binary::FIXED_RECORDS.merge(
          binary::POINT_ARRAY_RECORDS, binary::STATE_RECORDS, binary::OBJECT_RECORDS,
          Emf::Wmf::PaletteCodec::RECORDS, Emf::Wmf::RegionCodec::RECORDS, Emf::Wmf::BrushCodec::RECORDS,
          Emf::Wmf::BitmapCodec::RECORDS, Emf::Wmf::GeometryCodec::RECORDS, Emf::Wmf::DcEscapeCodec::RECORDS
        ).transform_values { |klass| "META_#{klass.name.split('::').last.upcase}".freeze }
         .merge(0x21 => "META_TEXTOUT", 0x32 => "META_EXTTEXTOUT", 0xFB => "META_CREATEFONTINDIRECT").freeze
      end

      private

      def type_name(format, code)
        case format
        when :emf then TYPE_NAMES.fetch(code) { format("UNKNOWN(0x%08X)", code).freeze }
        when :wmf then wmf_type_name(code)
        when :emf_plus then emf_plus_type_name(code)
        else raise ArgumentError, "invalid diagnostic format"
        end
      end

      def wmf_type_name(code)
        return "META_EOF" if code.zero?

        self.class.wmf_type_names.fetch(code & 0xFF) { format("WMF_UNKNOWN(0x%04X)", code).freeze }
      end

      def emf_plus_type_name(code)
        klass = Emf::EmfPlus::Records.registry[code]
        name = klass.name.split("::").last if klass
        name ||= EMF_PLUS_UNSUPPORTED_TYPE_NAMES[code]
        (name ? "EmfPlus#{name}" : format("EMFPLUS_UNKNOWN(0x%04X)", code)).freeze
      end
    end
  end
end
