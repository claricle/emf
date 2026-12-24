# frozen_string_literal: true

require "json"

module Eikogram
  module Emf
    # Measured record coverage: for every record type in the MS-WMF, MS-EMF and
    # MS-EMFPLUS type tables, whether the gem parses it, models it (typed
    # fields), serializes it from those fields, or only carries it opaquely.
    #
    # Per record:
    #   parsed     the reader keeps the record (every format retains unknown or
    #              untyped records verbatim, so this is true for every type)
    #   modeled    a typed class exposes the record's fields; a record with no
    #              payload beyond its framing counts as modeled
    #   serialized the typed fields are written back (every modeled record is)
    #   opaque     only an untyped body is kept and re-emitted verbatim
    #   opaque_by_spec  the specification itself defines the payload as opaque
    #              (GLS records, escapes); independent of modeled/opaque, so
    #              modeled + opaque == total still holds
    #
    # script/record_coverage checks the EMR registry against TODO.plan; this
    # counts, so a release can quote numbers.
    #
    # Counter (below) is the corpus-measured report in the shared schema
    # (docs/coverage-schema.json): decoded and generic occurrences per type.
    module Coverage
      # MS-WMF 2.1.1.1 RecordType: full 16-bit function numbers (the low byte is
      # the function the parser dispatches on).
      WMF_TYPES = {
        "META_EOF" => 0x0000, "META_SAVEDC" => 0x001E, "META_REALIZEPALETTE" => 0x0035,
        "META_SETPALENTRIES" => 0x0037, "META_CREATEPALETTE" => 0x00F7, "META_SETBKMODE" => 0x0102,
        "META_SETMAPMODE" => 0x0103, "META_SETROP2" => 0x0104, "META_SETRELABS" => 0x0105,
        "META_SETPOLYFILLMODE" => 0x0106, "META_SETSTRETCHBLTMODE" => 0x0107,
        "META_SETTEXTCHAREXTRA" => 0x0108, "META_RESTOREDC" => 0x0127, "META_INVERTREGION" => 0x012A,
        "META_PAINTREGION" => 0x012B, "META_SELECTCLIPREGION" => 0x012C, "META_SELECTOBJECT" => 0x012D,
        "META_SETTEXTALIGN" => 0x012E, "META_RESIZEPALETTE" => 0x0139,
        "META_DIBCREATEPATTERNBRUSH" => 0x0142, "META_SETLAYOUT" => 0x0149, "META_DELETEOBJECT" => 0x01F0,
        "META_CREATEPATTERNBRUSH" => 0x01F9, "META_SETBKCOLOR" => 0x0201, "META_SETTEXTCOLOR" => 0x0209,
        "META_SETTEXTJUSTIFICATION" => 0x020A, "META_SETWINDOWORG" => 0x020B, "META_SETWINDOWEXT" => 0x020C,
        "META_SETVIEWPORTORG" => 0x020D, "META_SETVIEWPORTEXT" => 0x020E, "META_OFFSETWINDOWORG" => 0x020F,
        "META_OFFSETVIEWPORTORG" => 0x0211, "META_LINETO" => 0x0213, "META_MOVETO" => 0x0214,
        "META_OFFSETCLIPRGN" => 0x0220, "META_FILLREGION" => 0x0228, "META_SETMAPPERFLAGS" => 0x0231,
        "META_SELECTPALETTE" => 0x0234, "META_CREATEPENINDIRECT" => 0x02FA,
        "META_CREATEFONTINDIRECT" => 0x02FB, "META_CREATEBRUSHINDIRECT" => 0x02FC,
        "META_POLYGON" => 0x0324, "META_POLYLINE" => 0x0325, "META_SCALEWINDOWEXT" => 0x0410,
        "META_SCALEVIEWPORTEXT" => 0x0412, "META_EXCLUDECLIPRECT" => 0x0415,
        "META_INTERSECTCLIPRECT" => 0x0416, "META_ELLIPSE" => 0x0418, "META_FLOODFILL" => 0x0419,
        "META_RECTANGLE" => 0x041B, "META_SETPIXEL" => 0x041F, "META_FRAMEREGION" => 0x0429,
        "META_ANIMATEPALETTE" => 0x0436, "META_TEXTOUT" => 0x0521, "META_POLYPOLYGON" => 0x0538,
        "META_EXTFLOODFILL" => 0x0548, "META_ROUNDRECT" => 0x061C, "META_PATBLT" => 0x061D,
        "META_ESCAPE" => 0x0626, "META_CREATEREGION" => 0x06FF, "META_ARC" => 0x0817, "META_PIE" => 0x081A,
        "META_CHORD" => 0x0830, "META_BITBLT" => 0x0922, "META_DIBBITBLT" => 0x0940,
        "META_EXTTEXTOUT" => 0x0A32, "META_STRETCHBLT" => 0x0B23, "META_DIBSTRETCHBLT" => 0x0B41,
        "META_SETDIBTODEV" => 0x0D33, "META_STRETCHDIB" => 0x0F43
      }.freeze

      # MS-EMFPLUS 2.1.1.1 RecordType.
      EMF_PLUS_TYPES = {
        "Header" => 0x4001, "EndOfFile" => 0x4002, "Comment" => 0x4003, "GetDC" => 0x4004,
        "MultiFormatStart" => 0x4005, "MultiFormatSection" => 0x4006, "MultiFormatEnd" => 0x4007,
        "Object" => 0x4008, "Clear" => 0x4009, "FillRects" => 0x400A, "DrawRects" => 0x400B,
        "FillPolygon" => 0x400C, "DrawLines" => 0x400D, "FillEllipse" => 0x400E, "DrawEllipse" => 0x400F,
        "FillPie" => 0x4010, "DrawPie" => 0x4011, "DrawArc" => 0x4012, "FillRegion" => 0x4013,
        "FillPath" => 0x4014, "DrawPath" => 0x4015, "FillClosedCurve" => 0x4016,
        "DrawClosedCurve" => 0x4017, "DrawCurve" => 0x4018, "DrawBeziers" => 0x4019,
        "DrawImage" => 0x401A, "DrawImagePoints" => 0x401B, "DrawString" => 0x401C,
        "SetRenderingOrigin" => 0x401D, "SetAntiAliasMode" => 0x401E, "SetTextRenderingHint" => 0x401F,
        "SetTextContrast" => 0x4020, "SetInterpolationMode" => 0x4021, "SetPixelOffsetMode" => 0x4022,
        "SetCompositingMode" => 0x4023, "SetCompositingQuality" => 0x4024, "Save" => 0x4025,
        "Restore" => 0x4026, "BeginContainer" => 0x4027, "BeginContainerNoParams" => 0x4028,
        "EndContainer" => 0x4029, "SetWorldTransform" => 0x402A, "ResetWorldTransform" => 0x402B,
        "MultiplyWorldTransform" => 0x402C, "TranslateWorldTransform" => 0x402D,
        "ScaleWorldTransform" => 0x402E, "RotateWorldTransform" => 0x402F, "SetPageTransform" => 0x4030,
        "ResetClip" => 0x4031, "SetClipRect" => 0x4032, "SetClipPath" => 0x4033, "SetClipRegion" => 0x4034,
        "OffsetClip" => 0x4035, "DrawDriverString" => 0x4036, "StrokeFillPath" => 0x4037,
        "SerializableObject" => 0x4038, "SetTSGraphics" => 0x4039, "SetTSClip" => 0x403A
      }.freeze

      # Records whose payload MS-EMF / MS-WMF define as opaque (implementation or
      # driver specific bytes), so carrying them verbatim is not a modeling gap.
      OPAQUE_BY_SPEC = {
        wmf: { "META_ESCAPE" => "MS-WMF 2.3.6: escape data is driver-defined and opaque" },
        emf: {
          "GLSRECORD" => "MS-EMF 2.3.9.1: GLS record data is opaque",
          "GLSBOUNDEDRECORD" => "MS-EMF 2.3.9.2: GLS bounded record data is opaque",
          "DRAWESCAPE" => "MS-EMF 2.3.6.1: escape data is driver-defined and opaque",
          "EXTESCAPE" => "MS-EMF 2.3.6.2: escape data is driver-defined and opaque",
          "NAMEDESCAPE" => "MS-EMF 2.3.6.3: escape data is driver-defined and opaque"
        },
        emf_plus: {}
      }.freeze

      # Fields every EMR wire record carries (the iType/nSize framing).
      EMR_HEADER_FIELDS = %i[i_type n_size].freeze

      # Names for the shared report contract (docs/coverage-schema.json, copied from
      # claricle/emf-rs at 0e2201f), keyed by wire code. They follow the
      # vocabularies in claricle/emf-rs crates/emf/src/coverage.rs.
      SCHEMA_NAMES = {
        "wmf" => WMF_TYPES.invert.freeze,
        "emf" => Emr::Binary::TypeCodes.constants(false).to_h do |name|
          [Emr::Binary::TypeCodes.const_get(name), "EMR_#{name}"]
        end.freeze,
        # emf-rs spells 0x4036 "EmfPlusDrawDriverstring".
        "emfplus" => EMF_PLUS_TYPES.to_h { |name, code| [code, "EmfPlus#{name}"] }
                                   .merge(0x4036 => "EmfPlusDrawDriverstring").freeze
      }.freeze

      module_function

      def report
        { wmf: wmf, emf: emf, emf_plus: emf_plus }
      end

      def wmf
        # META_EOF (function 0) has a typed model class and a serializer branch but
        # is not in TYPED_FUNCTIONS, which lists the functions with a payload.
        typed = Wmf::Binary::TYPED_FUNCTIONS + [0]
        section(WMF_TYPES.map do |name, code|
          entry(:wmf, name, code, typed.include?(code & 0xFF), format("0x%04X", code))
        end)
      end

      def emf
        by_code = Emr::Binary::Records::TYPE_TO_NAME
        section(Emr::Binary::TypeCodes.constants.sort_by { |c| Emr::Binary::TypeCodes.const_get(c) }.map do |const|
          code = Emr::Binary::TypeCodes.const_get(const)
          klass = emf_class(code, by_code)
          entry(:emf, const.to_s, code, klass && emf_typed?(klass), code.to_s)
        end)
      end

      def emf_plus
        registry = EmfPlus::Records.registry
        section(EMF_PLUS_TYPES.map do |name, code|
          entry(:emf_plus, name, code, registry.key?(code), format("0x%04X", code))
        end)
      end

      def emf_class(code, by_code)
        return Emr::Binary::Header if code == Emr::Binary::TypeCodes::HEADER

        name = by_code[code]
        name && Emr::Binary::Records.const_get(name)
      end

      # A record is opaque only when its sole payload is the untyped `rest :body`
      # tail and the class defines no accessors of its own over it. A record with
      # no payload at all (AbortPath, SaveDc, ...) is fully modeled by its
      # framing fields; a body-only record such as DrawEscape or
      # SetColorAdjustment is modeled when it exposes typed readers (and
      # writers) read from the body.
      def emf_typed?(klass)
        all = klass.new.field_names.map(&:to_sym)
        all - EMR_HEADER_FIELDS != [:body] || body_accessors?(klass, all)
      end

      # Own public methods that are not the field reader, writer and `?`
      # predicate that ClassFieldAccessors defines per BinData field (header
      # fields included).
      def body_accessors?(klass, fields)
        klass.public_instance_methods(false).any? do |name|
          !fields.include?(name.to_s.delete_suffix("=").delete_suffix("?").to_sym)
        end
      end

      def entry(format_key, name, code, modeled, label)
        reason = OPAQUE_BY_SPEC.fetch(format_key)[name]
        modeled = modeled ? true : false
        { name: name, code: code, id: label, parsed: true, modeled: modeled,
          serialized: modeled, opaque: !modeled,
          opaque_by_spec: !reason.nil?, opaque_by_spec_reason: reason }
      end

      def section(records)
        { totals: totals(records), records: records }
      end

      def totals(records)
        { total: records.size,
          parsed: records.count { |r| r[:parsed] },
          modeled: records.count { |r| r[:modeled] },
          serialized: records.count { |r| r[:serialized] },
          opaque: records.count { |r| r[:opaque] },
          opaque_by_spec: records.count { |r| r[:opaque_by_spec] } }
      end

      def json_report(data = report)
        JSON.pretty_generate(data)
      end

      def to_markdown(data = report)
        lines = ["| format | total | parsed | modeled | serialized | opaque | opaque_by_spec |", "|---|---|---|---|---|---|---|"]
        data.each do |name, section|
          t = section[:totals]
          lines << "| #{name} | #{t[:total]} | #{t[:parsed]} | #{t[:modeled]} | #{t[:serialized]} | #{t[:opaque]} | #{t[:opaque_by_spec]} |"
        end
        lines.join("\n")
      end

      # Use the Ruby decoder so the report measures Ruby coverage under any backend setting.
      def parse_file(path)
        bytes = File.binread(path)
        deferred = ResourceLimits.preflight(bytes, defer: true)
        case Detector.call(bytes)
        when :wmf_apm, :wmf_standard then Wmf::Parser.call(bytes)
        when :emf then Emr::Parser.call(bytes, deferred_admission: deferred)
        end
      end

      # Counts decoded and generic record occurrences across parsed metafiles,
      # in the shared report contract's row shape.
      class Counter
        def initialize
          @rows = SCHEMA_NAMES.transform_values do |types|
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
            SCHEMA_NAMES.fetch("wmf").find { |canonical, _name| canonical & 0xFF == code & 0xFF }&.last || "UNKNOWN"
          else
            "UNKNOWN"
          end
        end
      end
    end
  end
end
