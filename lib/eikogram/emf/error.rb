# frozen_string_literal: true

module Eikogram
  module Emf
    class Error < StandardError
      # Backend-neutral ParseEvidence for a failed header or framing check, or nil when none is available.
      attr_reader :evidence

      def with_evidence(evidence)
        @evidence ||= evidence
        self
      end
    end

    class FormatError < Error; end

    class ParseError < Error
      attr_reader :offset, :record_code

      def initialize(offset:, record_code:, message:)
        @offset = offset
        @record_code = record_code
        super(message)
      end
    end

    class ResourceLimitError < Error
      attr_reader :resource, :limit, :actual

      def initialize(resource:, limit:, actual:)
        @resource = resource
        @limit = limit
        @actual = actual
        super("#{resource} limit exceeded (#{actual} > #{limit})")
      end
    end

    class SerializeError < Error; end

    # A path that builds BinData records was entered from a worker Ractor.
    # BinData memoises class-level state on first use, reads a class variable on
    # every instantiation and mutates its class-level DSL parser on the way, so
    # only the Ractor that loaded the gem can build a wire: the pure-Ruby
    # backend parses in the main Ractor, and a worker Ractor parses on the
    # native backend.
    class MainRactorRequiredError < Error; end

    module EmfPlus
      class StaleStreamError < Error; end
    end
  end
end
