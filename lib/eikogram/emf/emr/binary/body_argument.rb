# frozen_string_literal: true

module Eikogram
  module Emf
    module Emr
      module Binary
        # Lets `new(body: bytes)` build a record whose `body` is a method rather
        # than a BinData field. BinData reads a lone Hash as values only when it
        # names a declared field, else as constructor parameters, so the bytes
        # were silently dropped. Extend a record class with this module.
        module BodyArgument
          def new(*args)
            value = args.first
            return super unless args.size == 1 && value.is_a?(Hash) && (value.key?(:body) || value.key?("body"))

            super(value, {})
          end
        end
      end
    end
  end
end
