# frozen_string_literal: true

module Eikogram
  module Emf
    module Emr
      module Binary
        autoload :Header, "eikogram/emf/emr/binary/header"
        autoload :Record, "eikogram/emf/emr/binary/record"
        autoload :WithBounds, "eikogram/emf/emr/binary/with_bounds"
        autoload :TypeCodes, "eikogram/emf/emr/binary/type_codes"
        autoload :FastFill, "eikogram/emf/emr/binary/fast_fill"
        autoload :PackPlan, "eikogram/emf/emr/binary/pack_plan"
        autoload :WireCopy, "eikogram/emf/emr/binary/fast_fill"
        autoload :ValueView, "eikogram/emf/emr/binary/value_view"
        autoload :Records, "eikogram/emf/emr/binary/records"
      end
    end
  end
end
