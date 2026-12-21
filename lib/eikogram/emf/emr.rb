# frozen_string_literal: true

module Eikogram
  module Emf
    module Emr
      autoload :Parser, "eikogram/emf/emr/parser"
      autoload :FilledRecord, "eikogram/emf/emr/filled_record"
      autoload :Serializer, "eikogram/emf/emr/serializer"
      autoload :PathAssociation, "eikogram/emf/emr/path_association"
      autoload :Binary, "eikogram/emf/emr/binary"
    end
  end
end
