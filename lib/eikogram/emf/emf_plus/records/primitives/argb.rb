# frozen_string_literal: true

require "bindata"

module Eikogram
  module Emf
    module EmfPlus
      module Records
        module Primitives
          # EmfPlusARGB (2.2.2.1): bytes are stored blue, green, red, alpha.
          class ARGB < Body
            endian :little
            uint8 :blue
            uint8 :green
            uint8 :red
            uint8 :alpha

            # The original 8-bit channels in RGBA order.
            def to_srgb_tuple
              [red.to_i, green.to_i, blue.to_i, alpha.to_i].freeze
            end

            # EMF+ ARGB values are stored sRGB; no record marks a colour as linear.
            def linear? = false
          end
        end
      end
    end
  end
end
