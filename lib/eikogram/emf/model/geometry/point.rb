# frozen_string_literal: true

module Eikogram
  module Emf
    module Model
      module Geometry
        class Point
          def initialize(x:, y:)
            @x = x
            @y = y
          end

          attr_reader :x, :y

          def self.from_wire(wire)
            new(x: wire.x, y: wire.y)
          end

          def to_wire
            Binary::Types::PointL.new(x: x, y: y)
          end

          def translate(dx, dy)
            self.class.new(x: x + dx, y: y + dy)
          end

          def ==(other)
            other.is_a?(self.class) && x == other.x && y == other.y
          end
          alias eql? ==

          def hash
            [self.class, x, y].hash
          end

          def inspect
            "#<#{self.class.name} x=#{x} y=#{y}>"
          end
        end
      end
    end
  end
end
