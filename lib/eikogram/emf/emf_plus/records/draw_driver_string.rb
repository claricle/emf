# frozen_string_literal: true

require "eikogram/emf/binary/float32_le"
require "eikogram/emf/text/utf16"
require "eikogram/emf/emf_plus/records/primitives/argb"
require "eikogram/emf/emf_plus/records/primitives/bounded_array"
require "eikogram/emf/emf_plus/records/primitives/point_f"

module Eikogram
  module Emf
    module EmfPlus
      module Records
        # EmfPlusDrawDriverString (2.3.4.6). The glyph position array always holds
        # GlyphCount elements, as the Size and DataSize formulas require.
        class DrawDriverString < Base
          TYPE = 0x4036
          SOLID_COLOR_FLAG = 0x8000
          OBJECT_ID_MASK = 0x00FF
          CMAP_LOOKUP = 0x00000001
          VERTICAL = 0x00000002
          REALIZED_ADVANCE = 0x00000004
          LIMIT_SUBPIXEL = 0x00000008

          class DrawDriverStringBody < Body
            endian :little
            uint32 :brush_id
            uint32 :options_flags
            uint32 :matrix_present
            uint32 :glyph_count
            bounded_array :glyphs, type: :uint16, element_size: 2, initial_length: :glyph_count
            bounded_array :glyph_positions, type: :point_f, element_size: 8, initial_length: :glyph_count
            array :transform_matrix, type: :float32_le, initial_length: 6, onlyif: -> { matrix_present == 1 }
          end
          BODY = DrawDriverStringBody

          def flag_fields = { solid_color: SOLID_COLOR_FLAG, font_object_id: OBJECT_ID_MASK }

          def solid_color? = flags.anybits?(SOLID_COLOR_FLAG)
          def font_object_id = flags & OBJECT_ID_MASK
          def brush_id = body.brush_id
          def brush_color = solid_color? ? Primitives::ARGB.read([brush_id].pack("V")) : nil
          def options_flags = body.options_flags
          def cmap_lookup? = options_flags.anybits?(CMAP_LOOKUP)
          def vertical? = options_flags.anybits?(VERTICAL)
          def realized_advance? = options_flags.anybits?(REALIZED_ADVANCE)
          def limit_subpixel? = options_flags.anybits?(LIMIT_SUBPIXEL)
          def matrix_present? = body.matrix_present == 1
          def glyph_count = body.glyph_count
          def glyphs = body.glyphs.to_a

          # Glyphs are UTF-16 code units only under CmapLookup; otherwise they are
          # font glyph indices and carry no text.
          def text
            return unless cmap_lookup?

            Eikogram::Emf::Text::Utf16.decode(glyphs.pack("v*")).string
          end

          def text_diagnostics
            return [] unless cmap_lookup?

            Eikogram::Emf::Text::Utf16.decode(glyphs.pack("v*")).diagnostics
          end

          def glyph_positions = body.glyph_positions.map { |p| [p.x, p.y] }
          def transform_matrix = matrix_present? ? body.transform_matrix.to_a : nil
        end
      end
    end
  end
end
