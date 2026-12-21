# frozen_string_literal: true

require "eikogram/emf/text/utf16"

require "eikogram/emf/binary/float32_le"
require "eikogram/emf/emf_plus/records/primitives/graphics_version"

module Eikogram
  module Emf
    module EmfPlus
      module Objects
        # EmfPlusFont (2.2.1.3).
        class Font < Typed
          FIXED_SIZE = 24
          LENGTH_OFFSET = 20

          # Anonymous until assigned so BinData does not register it as :font_body,
          # a name the EMR record field resolves by symbol.
          FontBody = Class.new(Records::Body) do
            endian :little
            graphics_version :version
            float32_le :em_size
            uint32 :size_unit
            int32 :font_style_flags
            uint32 :reserved
            uint32 :char_count
            string :family_name, read_length: -> { char_count * 2 }
          end
          BODY = FontBody

          def em_size = body.em_size
          def size_unit = body.size_unit
          def style_flags = body.font_style_flags

          def family_name
            Eikogram::Emf::Text::Utf16.decode(body.family_name.to_s).string
          end

          def text_diagnostics
            Eikogram::Emf::Text::Utf16.decode(body.family_name.to_s).diagnostics
          end

          private

          def check_bounds(data, logical)
            return if data.bytesize < FIXED_SIZE

            length = data.byteslice(LENGTH_OFFSET, 4).unpack1("V")
            require_room(data, logical, FIXED_SIZE + (length * 2), "FamilyName of #{length} characters")
          end
        end
      end
    end
  end
end
