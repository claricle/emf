# frozen_string_literal: true

require "bindata"
require "emf/emr/binary/bounded_fields"
require "emf/emr/binary/variable_buffers"
require "emf/emr/binary/record"

module Emf
  module Emr
    module Binary
      module Records
        # MS-EMF EMR_COLORCORRECTPALETTE: ihPalette, nFirstEntry,
        # nPalEntries and nReserved.
        class ColorCorrectPalette < Emf::Emr::Binary::Record
          include Emf::Emr::Binary::VariableBuffers
          include Emf::Emr::Binary::BoundedFields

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
