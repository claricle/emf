# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # Owns validated Ruby values, never a native document or its hydrator.
      class LazyWire
        XFORM_LEAVES = %i[m11 m12 m21 m22 dx dy].each_with_index.map { |name, index| [[:xform, name], 8 + (index * 4)] }.freeze
        TEXT_SCALE_LEAVES = [[[:ex_scale], 28], [[:ey_scale], 32]].freeze

        # Whole-record byte offsets of each float32 leaf, header included.
        FLOAT_LEAVES = {
          Emr::Binary::Records::SetWorldTransform => XFORM_LEAVES,
          Emr::Binary::Records::ModifyWorldTransform => XFORM_LEAVES,
          Emr::Binary::Records::AngleArc => [[[:start_angle], 20], [[:sweep_angle], 24]],
          Emr::Binary::Records::SetMiterLimit => [[[:miter_limit], 8]],
          Emr::Binary::Records::ExtTextOutA => TEXT_SCALE_LEAVES,
          Emr::Binary::Records::ExtTextOutW => TEXT_SCALE_LEAVES,
          Emr::Binary::Records::SmallTextOut => TEXT_SCALE_LEAVES
        }.freeze
        private_constant :XFORM_LEAVES, :TEXT_SCALE_LEAVES, :FLOAT_LEAVES

        def initialize(klass, fields, bytes, record)
          @klass = klass
          @fields = fields.merge(i_type: record.fetch(:type), n_size: bytes.bytesize)
          @bytes = bytes
        end

        def type_id
          @fields.fetch(:i_type)
        end

        def to_binary_s
          @bytes
        end

        def append_to(out)
          out << to_binary_s
        end

        def wire_class
          @klass
        end

        # No byte reader: these fields come from the hydrator, which may
        # disagree with the raw bytes (recovered records).
        def value_source
          nil
        end

        def materialize
          @klass.new(**@fields).tap { |wire| restore_float_bits(wire) }
        end

        def suffix(wire)
          Model::Emr::Records::WireAdapter.suffix_of(@bytes, wire)
        end

        private

        # The constructor only receives Floats, and Ruby has already canonicalised
        # any NaN payload on the way in; the record bytes still hold the original.
        def restore_float_bits(wire)
          FLOAT_LEAVES.fetch(@klass, []).each do |path, offset|
            path.inject(wire) { |node, name| node.public_send(name) }
                .assign_bits(@bytes.byteslice(offset, 4).unpack1("V"))
          end
        end
      end

      # Same contract as LazyWire for a fixed-layout record whose bytes alone
      # define the wire: no per-record field Hash is built at parse time, and
      # materialising reads the record bytes with the same FastFill the Ruby
      # backend parses with. Float leaves keep their original bits there.
      class FilledWire < Emr::FilledRecord
        # Native records have always answered a plain Integer type id.
        attr_reader :type_id

        # Snapshot families whose records the Ruby backend's fillers read from
        # bytes alone; any other family keeps its own validation in the Hydrator.
        FAMILIES = Ractor.make_shareable(Array.new(87) { |family| [2, 3, *5..32, *35..57, *60..86].include?(family) })
        # The filler of each EMR type, indexed by type; types past the table have none.
        # MAIN-RACTOR STATE: a filler is generated code over a BinData template and
        # memoises its pack plan on first use, so it can be neither read nor frozen
        # by a worker Ractor. A worker frames these records through the
        # Hydrator's field path instead, which answers the same records.
        FILLERS = Array.new(128) { |type| Emr::Binary::FastFill.for(type) || Emr::Binary::FastFill.for_points(type) }.freeze
        private_constant :FAMILIES, :FILLERS

        # The source for the fixed-layout or point-array record the snapshot
        # places at `offset` of the frozen `data`, or nil. `type_family` is the
        # snapshot table word, type | family << 32. The snapshot takes the type
        # and `length` from the record's own header, so they are not read again.
        # Recovered (family 0, including a count that overruns the bytes)
        # records keep the field path. The caller has bounds-checked the span.
        def self.for(type_family, offset, length, data)
          return unless Eikogram::Emf.main_ractor?

          type = type_family & 0xFFFF_FFFF
          filler = FILLERS[type]
          return unless filler && FAMILIES[type_family >> 32] && length >= filler.size

          new(filler, data, offset, length, type)
        end
      end
    end
  end
end
