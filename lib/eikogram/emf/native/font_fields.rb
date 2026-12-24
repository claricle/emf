# frozen_string_literal: true

require "eikogram/emf/emr/binary/font"

module Eikogram
  module Emf
    module Native
      # Converts family 90 semantic fields directly into editable font objects,
      # and answers them as a FontWire: the wire itself is made only when one is
      # asked for, exactly as every other native record's is, so a parse builds
      # no BinData object (a worker Ractor cannot — see FontWire).
      class FontFields
        LOG_FIELDS = %i[height width escapement orientation weight italic underline strike_out char_set
                        out_precision clip_precision quality pitch_and_family].freeze
        PANOSE_FIELDS = %i[family_type serif_style weight proportion contrast stroke_variation arm_style
                           letterform midline x_height].freeze

        def initialize(payload, raw)
          @payload = payload
          @raw = raw
          @position = 0
        end

        def call
          handle, kind, encoded_size = take(16).unpack("V2Q<")
          font_class, fields = font_fields(kind)
          validate_length(kind, encoded_size)
          FontWire.new(handle, font_class, fields, @raw)
        end

        private

        def font_fields(kind)
          case kind
          when 0 then [Emr::Binary::LogFont, log_font]
          when 1 then [Emr::Binary::LogFontPanose, panose]
          when 2 then [Emr::Binary::LogFontExDv, extended]
          else raise FormatError, "invalid native font variant"
          end
        end

        def take(length)
          raise FormatError, "invalid native font payload length" if length > @payload.bytesize - @position

          value = @payload.byteslice(@position, length)
          @position += length
          value
        end

        def log_font
          LOG_FIELDS.zip(take(28).unpack("l<5C8")).to_h.merge(facename: take(64).unpack("v32"))
        end

        def names
          { log_font: log_font, fullname: take(128).unpack("v64"), style: take(64).unpack("v32") }
        end

        def panose
          fields = names.merge(%i[version style_size match reserved].zip(take(16).unpack("V4")).to_h)
          fields.merge!(vendor_id: take(4).bytes, culture: take(4).unpack1("V"),
                        panose: PANOSE_FIELDS.zip(take(10).bytes).to_h, padding: take(2).bytes)
        end

        def extended
          fields = names.merge(script: take(64).unpack("v32"))
          signature, count = take(8).unpack("V2")
          raise FormatError, "invalid native font design vector" unless signature == 0x08007664 && count <= 16

          fields[:design_vector] = { signature: signature, num_axes: count, axis_values: take(count * 4).unpack("l<*") }
          fields[:trailing] = @raw.byteslice((12 + @position - 16)..) || "".b
          fields
        end

        def validate_length(kind, encoded_size)
          valid = valid_size?(kind, encoded_size)
          raise FormatError, "invalid native font payload length" unless valid && @position == @payload.bytesize
          return unless kind == 1

          omitted = @payload.byteslice((16 + encoded_size)..)
          raise FormatError, "invalid native partial font fields" unless omitted.bytes.all?(&:zero?)
        end

        def valid_size?(kind, encoded_size)
          case kind
          when 0 then encoded_size == 92 && @raw.bytesize == 104
          when 1 then (93..320).cover?(encoded_size) && @raw.bytesize == encoded_size + 12
          when 2 then encoded_size == @position - 16 && @raw.bytesize >= encoded_size + 12
          end
        end
      end

      # The lazy source of a font record (snapshot family 90): the object handle
      # and the semantic fields FontFields decoded from the native payload, plus
      # the record's own bytes. It answers the same contract as LazyWire — the
      # type id and the wire class without a wire, the bytes for serialization,
      # and the wire when one is asked for.
      #
      # The wire is EMR_CREATEFONTINDIRECTW over a BinData font, and a worker
      # Ractor cannot build one: BinData reads a class variable on every
      # instantiation and mutates its class-level DSL parser on the way, both of
      # which raise Ractor::IsolationError outside the main Ractor. So a parse
      # keeps the decoded fields and leaves the wire to whoever asks for it,
      # which is what every other native record already does. In the main Ractor
      # the wire is the one the eager path built.
      class FontWire
        RECORD_TYPE = 82

        def initialize(handle, font_class, font_fields, bytes)
          @handle = handle
          @font_class = font_class
          @font_fields = font_fields
          @bytes = bytes
        end

        # Native records answer a plain Integer type id.
        def type_id
          RECORD_TYPE
        end

        def wire_class
          Emr::Binary::Records::CreateFontIndirectW
        end

        # No byte reader: the fields come from the hydrator, which may disagree
        # with the raw bytes.
        def value_source
          nil
        end

        def to_binary_s
          @bytes
        end

        def append_to(out)
          out << @bytes
        end

        def materialize
          wire_class.new(i_type: RECORD_TYPE, n_size: @bytes.bytesize, ih_object: @handle).tap do |wire|
            wire.body.font = @font_class.new(@font_fields)
          end
        end

        def suffix(wire)
          Model::Emr::Records::WireAdapter.suffix_of(@bytes, wire)
        end
      end
    end
  end
end
