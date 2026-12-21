# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/state_record_body"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetTextJustification < Eikogram::Emf::Emr::Binary::Record
            include StateRecordBody

            BODY_SIZE = 8

            int32 :n_break_extra
            int32 :n_break_count
            rest :trailing
          end
        end
      end
    end
  end
end
