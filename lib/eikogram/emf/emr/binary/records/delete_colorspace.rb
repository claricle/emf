# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # MS-EMF EMR_DELETECOLORSPACE: ihCS deletes a logical color space.
          class DeleteColorspace < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::BoundedFields

            bounded :uint32, :ih_cs, ends: 12
            rest :trailing
          end
        end
      end
    end
  end
end
