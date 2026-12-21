# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetViewportExtEx < Eikogram::Emf::Emr::Binary::Record
            size_l :extent
          end
        end
      end
    end
  end
end
