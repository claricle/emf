# frozen_string_literal: true

module Eikogram
  module Emf
    module Model
      module Geometry
        autoload :Point, "eikogram/emf/model/geometry/point"
        autoload :PointF, "eikogram/emf/model/geometry/point_f"
        autoload :PointS, "eikogram/emf/model/geometry/point_s"
        autoload :Size, "eikogram/emf/model/geometry/size"
        autoload :Rect, "eikogram/emf/model/geometry/rect"
        autoload :RectS, "eikogram/emf/model/geometry/rect_s"
        autoload :Color, "eikogram/emf/model/geometry/color"
        autoload :Matrix, "eikogram/emf/model/geometry/matrix"
      end
    end
  end
end
