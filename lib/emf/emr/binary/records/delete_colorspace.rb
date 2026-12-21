# frozen_string_literal: true

require "bindata"
require "emf/emr/binary/bounded_fields"
require "emf/emr/binary/record"

module Emf
  module Emr
    module Binary
      module Records
        # MS-EMF EMR_DELETECOLORSPACE: ihCS deletes a logical color space.
        class DeleteColorspace < Emf::Emr::Binary::Record
          include Emf::Emr::Binary::BoundedFields

          bounded :uint32, :ih_cs, ends: 12
          rest :trailing
        end
      end
    end
  end
end
