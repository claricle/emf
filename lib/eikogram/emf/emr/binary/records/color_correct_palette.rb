# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/variable_buffers"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # MS-EMF EMR_COLORCORRECTPALETTE: ihPalette, nFirstEntry,
          # nPalEntries and nReserved.
          class ColorCorrectPalette < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::VariableBuffers
            include Eikogram::Emf::Emr::Binary::BoundedFields

            fixed_layout 24

            bounded :uint32, :ih_palette, ends: 24
            bounded :uint32, :first_entry, ends: 24
            bounded :uint32, :entry_count, ends: 24
            bounded :uint32, :reserved, ends: 24
            rest :trailing
          end
        end
      end
    end
  end
end
