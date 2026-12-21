# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetMiterLimit < Eikogram::Emf::Emr::Binary::Record
            float32_le :miter_limit
          end
        end
      end
    end
  end
end
