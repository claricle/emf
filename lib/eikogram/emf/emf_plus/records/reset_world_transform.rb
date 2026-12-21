# frozen_string_literal: true

module Eikogram
  module Emf
    module EmfPlus
      module Records
        # EmfPlusResetWorldTransform (2.3.9.2): no body; Flags are unused.
        class ResetWorldTransform < Base
          TYPE = 0x402B

          class ResetWorldTransformBody < Body
            endian :little
          end
          BODY = ResetWorldTransformBody
        end
      end
    end
  end
end
