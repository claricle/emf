# frozen_string_literal: true

require "bindata"

module Eikogram
  module Emf
    autoload :VERSION, "eikogram/emf/version"
    autoload :Error, "eikogram/emf/error"
    autoload :FormatError, "eikogram/emf/error"
    autoload :ParseError, "eikogram/emf/error"
    autoload :SerializeError, "eikogram/emf/error"
    autoload :ResourceLimitError, "eikogram/emf/error"
    autoload :ResourceLimits, "eikogram/emf/resource_limits"
    autoload :ParseEvidence, "eikogram/emf/parse_evidence"
    autoload :ParseEvidenceBuilder, "eikogram/emf/parse_evidence"
    autoload :Backend, "eikogram/emf/backend"
    autoload :Native, "eikogram/emf/native"
    autoload :Detector, "eikogram/emf/detector"
    autoload :Binary, "eikogram/emf/binary"
    autoload :Model, "eikogram/emf/model"
    autoload :Visitors, "eikogram/emf/visitors"
    autoload :Wmf, "eikogram/emf/wmf"
    autoload :Emr, "eikogram/emf/emr"
    autoload :EmfPlus, "eikogram/emf/emf_plus"
    autoload :Conformance, "eikogram/emf/conformance"
    autoload :FontInventory, "eikogram/emf/font_inventory"
    autoload :TextInventory, "eikogram/emf/text_inventory"
    autoload :ColorContext, "eikogram/emf/color_context"
    autoload :Coverage, "eikogram/emf/coverage"
    autoload :Lossiness, "eikogram/emf/lossiness"

    class << self
      def backend
        Backend.resolved
      end

      def parse(bytes)
        Backend.parse(bytes)
      end

      def parse_file(path)
        parse(File.read(path, mode: "rb"))
      end

      def serialize(metafile, canonical: false)
        Backend.serialize(metafile, canonical: canonical)
      end

      def serialize_file(metafile, path, canonical: false)
        File.binwrite(path, serialize(metafile, canonical: canonical))
      end

      def detect_format(bytes)
        case Detector.call(bytes)
        when :wmf_apm, :wmf_standard then :wmf
        when :emf then :emf
        end
      end
    end

    # Eager-load the shared bindata primitives so that BinData::RegisteredClasses
    # knows about `rectl`, `point_l`, `color_ref`, etc. before any record class
    # is autoloaded. Referencing the constant triggers the autoload of
    # emf/binary/types, which calls register() for each primitive.
    Binary::Types
  end
end
