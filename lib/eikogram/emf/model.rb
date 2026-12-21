# frozen_string_literal: true

module Eikogram
  module Emf
    module Model
      autoload :Diagnostic, "eikogram/emf/model/diagnostic"
      autoload :Metafile, "eikogram/emf/model/metafile"
      autoload :Record, "eikogram/emf/model/record"
      autoload :Visitor, "eikogram/emf/model/visitor"
      autoload :Geometry, "eikogram/emf/model/geometry"
      autoload :Emr, "eikogram/emf/model/emr"
      autoload :Wmf, "eikogram/emf/model/wmf"
    end
  end
end
