# frozen_string_literal: true

require "emf"
require "json"

module Emf
  # Shared report contract: docs/coverage-schema.json, copied from claricle/emf-rs at 0e2201f.
  module Coverage
    # Spec vocabularies from claricle/emf-rs crates/emf/src/coverage.rs.
    WMF_TYPES = {
      0x0000 => "META_EOF",
      0x001E => "META_SAVEDC",
      0x0035 => "META_REALIZEPALETTE",
      0x0037 => "META_SETPALENTRIES",
      0x00F7 => "META_CREATEPALETTE",
      0x0102 => "META_SETBKMODE",
      0x0103 => "META_SETMAPMODE",
      0x0104 => "META_SETROP2",
      0x0105 => "META_SETRELABS",
      0x0106 => "META_SETPOLYFILLMODE",
      0x0107 => "META_SETSTRETCHBLTMODE",
      0x0108 => "META_SETTEXTCHAREXTRA",
      0x0127 => "META_RESTOREDC",
      0x012A => "META_INVERTREGION",
      0x012B => "META_PAINTREGION",
      0x012C => "META_SELECTCLIPREGION",
      0x012D => "META_SELECTOBJECT",
      0x012E => "META_SETTEXTALIGN",
      0x0139 => "META_RESIZEPALETTE",
      0x0142 => "META_DIBCREATEPATTERNBRUSH",
      0x0149 => "META_SETLAYOUT",
      0x01F0 => "META_DELETEOBJECT",
      0x01F9 => "META_CREATEPATTERNBRUSH",
      0x0201 => "META_SETBKCOLOR",
      0x0209 => "META_SETTEXTCOLOR",
      0x020A => "META_SETTEXTJUSTIFICATION",
      0x020B => "META_SETWINDOWORG",
      0x020C => "META_SETWINDOWEXT",
      0x020D => "META_SETVIEWPORTORG",
      0x020E => "META_SETVIEWPORTEXT",
      0x020F => "META_OFFSETWINDOWORG",
      0x0211 => "META_OFFSETVIEWPORTORG",
      0x0213 => "META_LINETO",
      0x0214 => "META_MOVETO",
      0x0220 => "META_OFFSETCLIPRGN",
      0x0228 => "META_FILLREGION",
      0x0231 => "META_SETMAPPERFLAGS",
      0x0234 => "META_SELECTPALETTE",
      0x02FA => "META_CREATEPENINDIRECT",
      0x02FB => "META_CREATEFONTINDIRECT",
      0x02FC => "META_CREATEBRUSHINDIRECT",
      0x0324 => "META_POLYGON",
      0x0325 => "META_POLYLINE",
      0x0410 => "META_SCALEWINDOWEXT",
      0x0412 => "META_SCALEVIEWPORTEXT",
      0x0415 => "META_EXCLUDECLIPRECT",
      0x0416 => "META_INTERSECTCLIPRECT",
      0x0418 => "META_ELLIPSE",
      0x0419 => "META_FLOODFILL",
      0x041B => "META_RECTANGLE",
      0x041F => "META_SETPIXEL",
      0x0429 => "META_FRAMEREGION",
      0x0436 => "META_ANIMATEPALETTE",
      0x0521 => "META_TEXTOUT",
      0x0538 => "META_POLYPOLYGON",
      0x0548 => "META_EXTFLOODFILL",
      0x061C => "META_ROUNDRECT",
      0x061D => "META_PATBLT",
      0x0626 => "META_ESCAPE",
      0x06FF => "META_CREATEREGION",
      0x0817 => "META_ARC",
      0x081A => "META_PIE",
      0x0830 => "META_CHORD",
      0x0922 => "META_BITBLT",
      0x0940 => "META_DIBBITBLT",
      0x0A32 => "META_EXTTEXTOUT",
      0x0B23 => "META_STRETCHBLT",
      0x0B41 => "META_DIBSTRETCHBLT",
      0x0D33 => "META_SETDIBTODEV",
      0x0F43 => "META_STRETCHDIB"
    }.freeze

    EMF_PLUS_TYPES = {
      0x4001 => "EmfPlusHeader",
      0x4002 => "EmfPlusEndOfFile",
      0x4003 => "EmfPlusComment",
      0x4004 => "EmfPlusGetDC",
      0x4005 => "EmfPlusMultiFormatStart",
      0x4006 => "EmfPlusMultiFormatSection",
      0x4007 => "EmfPlusMultiFormatEnd",
      0x4008 => "EmfPlusObject",
      0x4009 => "EmfPlusClear",
      0x400A => "EmfPlusFillRects",
      0x400B => "EmfPlusDrawRects",
      0x400C => "EmfPlusFillPolygon",
      0x400D => "EmfPlusDrawLines",
      0x400E => "EmfPlusFillEllipse",
      0x400F => "EmfPlusDrawEllipse",
      0x4010 => "EmfPlusFillPie",
      0x4011 => "EmfPlusDrawPie",
      0x4012 => "EmfPlusDrawArc",
      0x4013 => "EmfPlusFillRegion",
      0x4014 => "EmfPlusFillPath",
      0x4015 => "EmfPlusDrawPath",
      0x4016 => "EmfPlusFillClosedCurve",
      0x4017 => "EmfPlusDrawClosedCurve",
      0x4018 => "EmfPlusDrawCurve",
      0x4019 => "EmfPlusDrawBeziers",
      0x401A => "EmfPlusDrawImage",
      0x401B => "EmfPlusDrawImagePoints",
      0x401C => "EmfPlusDrawString",
      0x401D => "EmfPlusSetRenderingOrigin",
      0x401E => "EmfPlusSetAntiAliasMode",
      0x401F => "EmfPlusSetTextRenderingHint",
      0x4020 => "EmfPlusSetTextContrast",
      0x4021 => "EmfPlusSetInterpolationMode",
      0x4022 => "EmfPlusSetPixelOffsetMode",
      0x4023 => "EmfPlusSetCompositingMode",
      0x4024 => "EmfPlusSetCompositingQuality",
      0x4025 => "EmfPlusSave",
      0x4026 => "EmfPlusRestore",
      0x4027 => "EmfPlusBeginContainer",
      0x4028 => "EmfPlusBeginContainerNoParams",
      0x4029 => "EmfPlusEndContainer",
      0x402A => "EmfPlusSetWorldTransform",
      0x402B => "EmfPlusResetWorldTransform",
      0x402C => "EmfPlusMultiplyWorldTransform",
      0x402D => "EmfPlusTranslateWorldTransform",
      0x402E => "EmfPlusScaleWorldTransform",
      0x402F => "EmfPlusRotateWorldTransform",
      0x4030 => "EmfPlusSetPageTransform",
      0x4031 => "EmfPlusResetClip",
      0x4032 => "EmfPlusSetClipRect",
      0x4033 => "EmfPlusSetClipPath",
      0x4034 => "EmfPlusSetClipRegion",
      0x4035 => "EmfPlusOffsetClip",
      0x4036 => "EmfPlusDrawDriverstring",
      0x4037 => "EmfPlusStrokeFillPath",
      0x4038 => "EmfPlusSerializableObject",
      0x4039 => "EmfPlusSetTSGraphics",
      0x403A => "EmfPlusSetTSClip"
    }.freeze

    EMF_TYPES = Emr::Binary::TypeCodes.constants(false).to_h do |name|
      [Emr::Binary::TypeCodes.const_get(name), "EMR_#{name}"]
    end.freeze
    TYPES = { "wmf" => WMF_TYPES, "emf" => EMF_TYPES, "emfplus" => EMF_PLUS_TYPES }.freeze

    # Use the Ruby decoder so the report measures Ruby coverage under any backend setting.
    def self.parse_file(path)
      bytes = File.binread(path)
      deferred = ResourceLimits.preflight(bytes, defer: true)
      case Detector.call(bytes)
      when :wmf_apm, :wmf_standard then Wmf::Parser.call(bytes)
      when :emf then Emr::Parser.call(bytes, deferred_admission: deferred)
      end
    end

    class Counter
      def initialize
        @rows = TYPES.transform_values do |types|
          types.to_h { |code, name| [code, { "type" => code, "name" => name, "decoded" => 0, "generic" => 0 }] }
        end
      end

      def add(metafile)
        if metafile.format == :wmf
          metafile.records.each do |record|
            tally("wmf", record.type_id, !record.is_a?(Model::Wmf::Records::UnknownRecord))
          end
        else
          tally("emf", 1, true)
          metafile.records.each do |record|
            tally("emf", record.type_id, record.wire_class != Emr::Binary::Records::Raw)
          end
          metafile.emf_plus_stream&.each_record do |handle|
            tally("emfplus", handle.record.type, !handle.record.is_a?(EmfPlus::Records::Unknown))
          end
        end
        self
      end

      def rows
        @rows.flat_map do |format, types|
          types.sort.map { |_code, row| { "format" => format }.merge(row) }
        end
      end

      def to_json(*args)
        rows.to_json(*args)
      end

      private

      def tally(format, code, decoded)
        code = code.to_i
        row = @rows.fetch(format)[code] ||= {
          "type" => code, "name" => name_for(format, code), "decoded" => 0, "generic" => 0
        }
        row[decoded ? "decoded" : "generic"] += 1
      end

      def name_for(format, code)
        if format == "wmf" && code.anybits?(0xFF)
          WMF_TYPES.find { |canonical, _name| canonical & 0xFF == code & 0xFF }&.last || "UNKNOWN"
        else
          "UNKNOWN"
        end
      end
    end
  end
end
