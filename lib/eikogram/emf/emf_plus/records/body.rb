# frozen_string_literal: true

require "bindata"
require "eikogram/emf/binary/class_field_accessors"

module Eikogram
  module Emf
    module EmfPlus
      module Records
        # Base of every BinData structure declared under Records. Its fields are
        # always class-level, so the accessors are defined once per class.
        class Body < BinData::Record
          prepend Eikogram::Emf::Binary::ClassFieldAccessors

          # BinData 3 registers named records under their own namespace, so the
          # shared Primitives are no longer reachable by bare name from here.
          # Lookup joins this suffix to every ancestor namespace up to the root,
          # so the root-absolute path also serves anonymously built bodies.
          search_namespace :eikogram_emf_emf_plus_records_primitives
        end
      end
    end
  end
end
