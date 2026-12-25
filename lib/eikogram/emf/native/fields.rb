# frozen_string_literal: true

require_relative "palette_fields"
require_relative "legacy_state_fields"

module Eikogram
  module Emf
    module Native
      module Fields
        def self.comment(payload, raw)
          raise FormatError, "invalid native COMMENT payload" if payload.bytesize < 8

          count = payload.unpack1("Q<")
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == 8 + count

          data = payload.byteslice(8..) + (raw.byteslice((12 + count)..) || "".b)
          [Emr::Binary::Records::Comment, { cb_data: count, data: data }]
        end

        def self.eof(payload, raw)
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == 12 && raw.bytesize >= 20

          # The public Ruby wire keeps the fixed word and opaque remainder even
          # when the native EOF model reads nSizeLast from the record's final word.
          entries, offset, last = raw.byteslice(8, 12).unpack("V3")
          [Emr::Binary::Records::Eof, { n_pal_entries: entries, off_pal_entries: offset, n_size_last: last, body: raw.byteslice(20..) }]
        end

        def self.point_array(payload, family)
          klass, width, count_field, points_field = FieldTables::POINT_ARRAYS.fetch(family)
          raise FormatError, "invalid native point array payload" if payload.bytesize < 24

          count = payload.byteslice(16, 8).unpack1("Q<")
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == 24 + (count * width)

          ResourceLimits::EmfRecords.check_count(count)

          bounds = %i[left top right bottom].zip(payload.unpack("l<4")).to_h
          format = width == 8 ? "l<*" : "s<*"
          points = payload.byteslice(24..).unpack(format).each_slice(2).map { |x, y| { x: x, y: y } }
          [klass, { rcl_bounds: bounds, count_field => count, points_field => points }]
        end

        def self.multi_point_array(payload, family)
          klass, width, total_field, points_field = FieldTables::MULTI_POINT_ARRAYS.fetch(family)
          raise FormatError, "invalid native multi array payload" if payload.bytesize < 32

          poly_count, point_count = payload.byteslice(16, 16).unpack("Q<2")
          counts_size = poly_count * 4
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == 32 + counts_size + (point_count * width)

          ResourceLimits::EmfRecords.check_count(poly_count)
          ResourceLimits::EmfRecords.check_count(point_count)

          bounds = %i[left top right bottom].zip(payload.unpack("l<4")).to_h
          counts = payload.byteslice(32, counts_size).unpack("V*")
          format = width == 8 ? "l<*" : "s<*"
          points = payload.byteslice((32 + counts_size)..).unpack(format).each_slice(2).map { |x, y| { x: x, y: y } }
          [klass, { rcl_bounds: bounds, n_polys: poly_count, a_poly_counts: counts,
                    total_field => point_count, points_field => points }]
        end

        def self.poly_draw(payload, family)
          klass, width, count_field, points_field = FieldTables::POLY_DRAW.fetch(family)
          raise FormatError, "invalid native PolyDraw payload" if payload.bytesize < 24

          count = payload.byteslice(16, 8).unpack1("Q<")
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == 24 + (count * (width + 1))

          ResourceLimits::EmfRecords.check_count(count)

          bounds = %i[left top right bottom].zip(payload.unpack("l<4")).to_h
          format = width == 8 ? "l<*" : "s<*"
          points = payload.byteslice(24, count * width).unpack(format).each_slice(2).map { |x, y| { x: x, y: y } }
          types = payload.byteslice((24 + (count * width))..).unpack("C*")
          [klass, { rcl_bounds: bounds, count_field => count, points_field => points, ab_types: types }]
        end

        def self.ext_text(payload, family, raw)
          raise FormatError, "invalid native text payload length" if payload.bytesize < 104

          count, dx_present, dx_count, dx_first, string_present, string_length, dx_length = payload.byteslice(60, 44).unpack("Q<VQ<V2Q<2")
          width = family == 74 ? 1 : 2
          expected = 104 + (count * width) + (dx_count * 4) + string_length + dx_length
          raise FormatError, "invalid native text payload length" unless payload.bytesize == expected

          options, rectangle_present = payload.byteslice(36, 8).unpack("V2")
          text_layout!(options, rectangle_present, count, dx_present, dx_count, dx_first, string_present, string_length, dx_length)

          buffers = text_parts(payload, count, width, dx_count, string_length, dx_length, string_present, dx_present)
          buffers.reverse! if dx_first == 1
          offsets, trailing = text_buffers(buffers, rectangle_present == 1 ? 76 : 60, raw)
          fields = text_scalars(payload)
          fields.merge!(n_chars: count, off_string: offsets.fetch(false, 0), f_options: options,
                        off_dx: offsets.fetch(true, 0), trailing: trailing)
          fields[:rcl] = %i[left top right bottom].zip(payload.byteslice(44, 16).unpack("l<4")).to_h if rectangle_present == 1
          klass = family == 74 ? Emr::Binary::Records::ExtTextOutA : Emr::Binary::Records::ExtTextOutW
          [klass, fields]
        end

        def self.text_scalars(payload)
          {
            rcl_bounds: %i[left top right bottom].zip(payload.unpack("l<4")).to_h,
            i_graphics_mode: payload.byteslice(16, 4).unpack1("V"),
            ex_scale: payload.byteslice(20, 4).unpack1("e"), ey_scale: payload.byteslice(24, 4).unpack1("e"),
            ptl_reference: %i[x y].zip(payload.byteslice(28, 8).unpack("l<2")).to_h
          }
        end

        def self.text_layout!(options, rectangle, count, dx_present, dx_count, dx_first, string_present, string_length, dx_length)
          flags = [rectangle, dx_present, dx_first, string_present]
          valid = flags.all? { |flag| (0..1).cover?(flag) } && rectangle == (options.nobits?(0x100) ? 1 : 0)
          expected_dx = count * (options.nobits?(0x2000) ? 1 : 2)
          valid &&= text_dx_valid?(dx_present, dx_count, expected_dx, dx_length, dx_first)
          valid &&= string_present == 1 || (count.zero? && string_length.zero?)
          raise FormatError, "invalid native text layout" unless valid
        end

        def self.text_dx_valid?(present, count, expected, padding, first)
          present == 1 ? count == expected : [count, padding, first].all?(&:zero?)
        end

        def self.text_parts(payload, count, width, dx_count, string_length, dx_length, string_present, dx_present)
          text_end = 104 + (count * width)
          dx_end = text_end + (dx_count * 4)
          [[false, string_present, payload.byteslice(104...text_end), payload.byteslice(dx_end, string_length), width],
           [true, dx_present, payload.byteslice(text_end...dx_end), payload.byteslice(dx_end + string_length, dx_length), 4]]
        end

        def self.text_buffers(buffers, fixed, raw)
          offsets = {}
          trailing = "".b
          buffers.each do |is_dx, present, bytes, padding, alignment|
            next if present.zero?

            trailing << padding
            offset = fixed + trailing.bytesize
            raise FormatError, "invalid native text buffer alignment" unless (offset % alignment).zero?

            offsets[is_dx] = offset
            trailing << bytes
          end
          consumed = fixed + trailing.bytesize
          raise FormatError, "invalid native text record span" if consumed > raw.bytesize

          [offsets, trailing + raw.byteslice(consumed..)]
        end

        def self.extended_pen(payload, raw)
          raise FormatError, "invalid native extended pen payload" if payload.bytesize < 76

          count = payload.byteslice(24, 8).unpack1("Q<")
          info, bits, first = payload.byteslice(32, 12).unpack("V3")
          lengths = payload.byteslice(44, 32).unpack("Q<4")
          raise FormatError, "invalid native extended pen length" unless payload.bytesize == 76 + (count * 4) + lengths.sum

          pen_layout!([info, bits, first], lengths)
          ResourceLimits::EmfRecords.check_count(count, record_bytes: payload.bytesize)

          cursor = 76 + (count * 4)
          parts = lengths.map do |length|
            bytes = payload.byteslice(cursor, length)
            cursor += length
            bytes
          end
          offsets, buffers = pen_buffers(parts, [info, bits], first, 52 + (count * 4), raw)
          values = payload.unpack("V6")
          [Emr::Binary::Records::ExtCreatePen,
           { ih_pen: values[0], pen_style: values[1], width: values[2], brush_style: values[3],
             color: %i[red green blue reserved].zip(payload.byteslice(16, 4).unpack("C4")).to_h,
             brush_hatch: values[5], num_style_entries: count, style_entries: payload.byteslice(76, count * 4).unpack("V*"),
             off_bmi: offsets[0], cb_bmi: lengths[0], off_bits: offsets[1], cb_bits: lengths[1], buffers: buffers }]
        end

        def self.pen_layout!(flags, lengths)
          valid = flags.all? { |flag| (0..1).cover?(flag) }
          valid &&= flags[0] == 1 || [lengths[0], lengths[2]].all?(&:zero?)
          valid &&= flags[1] == 1 || [lengths[1], lengths[3], flags[2]].all?(&:zero?)
          raise FormatError, "invalid native extended pen layout" unless valid
        end

        def self.pen_buffers(parts, presence, first, fixed, raw)
          offsets = [0, 0]
          buffers = {}
          cursor = fixed
          (first == 1 || presence == [0, 1] ? [1, 0] : [0, 1]).each_with_index do |kind, index|
            prefix = index.zero? ? "first" : "second"
            padding, bytes = parts.values_at(kind + 2, kind)
            cursor += padding.bytesize
            if presence[kind] == 1
              raise FormatError, "invalid native extended pen alignment" unless (cursor % 4).zero?

              # Empty buffers can retain offsets into fixed fields without consuming bytes.
              original = raw.byteslice(12 + (kind * 8), 4).unpack1("V")
              offsets[kind] = bytes.empty? && (8...fixed).cover?(original) ? original : cursor
            end
            buffers[:"#{prefix}_padding"] = padding
            buffers[:"#{prefix}_bitmap"] = bytes
            cursor += bytes.bytesize
          end
          raise FormatError, "invalid native extended pen span" if cursor > raw.bytesize

          buffers[:trailing] = raw.byteslice(cursor..)
          [offsets, buffers]
        end

        def self.region(payload, family, raw)
          klass = [Emr::Binary::Records::FillRgn, Emr::Binary::Records::FrameRgn,
                   Emr::Binary::Records::InvertRgn, Emr::Binary::Records::PaintRgn,
                   Emr::Binary::Records::ExtSelectClipRgn].fetch(family - 76)
          fixed = { 76 => 20, 77 => 28, 78 => 16, 79 => 16, 80 => 8 }.fetch(family)
          raise FormatError, "invalid native region payload" if payload.bytesize < fixed

          fields = region_scalars(payload, family)
          data = optional_region_data(payload, family, fixed)
          count = data ? 32 + (data.fetch(:count_rects) * 16) + data.fetch(:trailing).bytesize : 0
          wire_fixed = family == 80 ? 16 : fixed + 12
          raise FormatError, "invalid native region span" if raw.bytesize < wire_fixed + count

          fields[:cb_rgn_data] = count
          fields[:body] = raw.byteslice((wire_fixed + count)..)
          fields[:rgn_data] = data if data
          [klass, fields]
        end

        def self.optional_region_data(payload, family, fixed)
          present = family == 80 ? payload.byteslice(4, 4).unpack1("V") : 1
          raise FormatError, "invalid native region presence" unless (0..1).cover?(present)
          return region_data(payload.byteslice(fixed..)) if present == 1

          raise FormatError, "invalid native clip reset" unless payload.bytesize == fixed

          nil
        end

        def self.region_scalars(payload, family)
          return { dw_mode: payload.unpack1("V") } if family == 80

          fields = { rcl_bounds: %i[left top right bottom].zip(payload.unpack("l<4")).to_h }
          fields[:ih_brush] = payload.byteslice(16, 4).unpack1("V") if [76, 77].include?(family)
          fields[:szl_stroke] = %i[cx cy].zip(payload.byteslice(20, 8).unpack("l<2")).to_h if family == 77
          fields
        end

        def self.region_data(payload)
          raise FormatError, "invalid native region data" if payload.bytesize < 36

          count, extra = payload.byteslice(20, 16).unpack("Q<2")
          expected = 36 + (count * 16) + extra
          raise FormatError, "invalid native region data length" unless payload.bytesize == expected

          ResourceLimits::EmfRecords.check_count(count, record_bytes: 32 + (count * 16) + extra)

          axes = %i[left top right bottom]
          rectangles = payload.byteslice(36, count * 16).unpack("l<*").each_slice(4).map { |values| axes.zip(values).to_h }
          { header_size: 32, region_type: payload.unpack1("V"), count_rects: count, rgn_size: count * 16,
            bounds: axes.zip(payload.byteslice(4, 16).unpack("l<4")).to_h,
            rectangles: rectangles, trailing: payload.byteslice(36 + (count * 16), extra) }
        end

        def self.call(payload, family)
          return LegacyStateFields.call(payload, family) if [68, 73].include?(family)

          klass, *layouts = FieldTables::LAYOUTS.fetch(family)
          raise FormatError, "invalid native typed payload length" unless payload.bytesize == layouts.sum { |_, _, _, length| length }

          offset = 0
          fields = layouts.to_h do |field, axes, format, length|
            values = payload.byteslice(offset, length).unpack(format)
            offset += length
            [field, axes ? axes.zip(values).to_h : values.first]
          end
          [klass, fields]
        end
      end
    end
  end
end
