# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class RealizePalette < Eikogram::Emf::Emr::Binary::Record
            rest :trailing
          end
        end
      end
    end
  end
end
