# frozen_string_literal: true

require "bindata"

module Eikogram
  module Emf
    autoload :Context, "eikogram/emf/context"
    autoload :VERSION, "eikogram/emf/version"
    autoload :Error, "eikogram/emf/error"
    autoload :FormatError, "eikogram/emf/error"
    autoload :ParseError, "eikogram/emf/error"
    autoload :SerializeError, "eikogram/emf/error"
    autoload :MainRactorRequiredError, "eikogram/emf/error"
    autoload :ResourceLimitError, "eikogram/emf/error"
    autoload :ResourceLimits, "eikogram/emf/resource_limits"
    autoload :ParseEvidence, "eikogram/emf/parse_evidence"
    autoload :ParseEvidenceBuilder, "eikogram/emf/parse_evidence"
    autoload :Backend, "eikogram/emf/backend"
    autoload :Native, "eikogram/emf/native"
    autoload :Detector, "eikogram/emf/detector"
    autoload :Binary, "eikogram/emf/binary"
    autoload :Model, "eikogram/emf/model"
    autoload :Visitors, "eikogram/emf/visitors"
    autoload :Wmf, "eikogram/emf/wmf"
    autoload :Emr, "eikogram/emf/emr"
    autoload :EmfPlus, "eikogram/emf/emf_plus"
    autoload :Conformance, "eikogram/emf/conformance"
    autoload :FontInventory, "eikogram/emf/font_inventory"
    autoload :TextInventory, "eikogram/emf/text_inventory"
    autoload :ColorContext, "eikogram/emf/color_context"
    autoload :Coverage, "eikogram/emf/coverage"
    autoload :Lossiness, "eikogram/emf/lossiness"

    # The Ractor that loaded the gem: the only one allowed to publish global
    # read-only content (see .read_only).
    MAIN_RACTOR = Ractor.current

    # The context of the main Ractor, built while the gem loads. It is one
    # object for every thread of the main Ractor on every Ruby version — before
    # 3.4 the per-Ractor fallback storage is per thread, which would rebuild the
    # context's caches per thread — and no thread can be the first to build it
    # twice. A worker Ractor never reads this constant.
    MAIN_CONTEXT = Context.new

    # The key a worker Ractor's context is stored under.
    CONTEXT_KEY = :eikogram_emf_context

    # Why most paths that need the main Ractor need it: bindata keeps its state
    # on the record classes it reads, writes and mutates as it goes.
    BINDATA_CLASS_STATE = "bindata keeps its state on the record classes"
    private_constant :MAIN_RACTOR, :MAIN_CONTEXT, :CONTEXT_KEY, :BINDATA_CLASS_STATE

    class << self
      # The context of the current Ractor: the per-Ractor registries, the
      # lazily built objects and the locks (Eikogram::Emf::Context).
      #
      # A worker Ractor keeps its context in Ractor-local storage —
      # Ractor.current[] on Ruby 3.4+, Thread.current[] before it — because a
      # class-level instance variable raises Ractor::IsolationError there.
      def context
        return MAIN_CONTEXT if MAIN_RACTOR.equal?(Ractor.current)

        store = Ractor.current.respond_to?(:[]) ? Ractor.current : Thread.current
        store[CONTEXT_KEY] ||= Context.new
      end

      # Whether this is the Ractor that loaded the gem.
      def main_ractor? = MAIN_RACTOR.equal?(Ractor.current)

      # GLOBAL READ-ONLY content: the block runs once per Ractor, its value is
      # deep-frozen with Ractor.make_shareable and — from the main Ractor —
      # published as the constant `name` of `owner`, so every Ractor reads the
      # same shareable object. A worker Ractor that reaches the build first keeps
      # its own shareable copy in its context, because only the main Ractor may
      # define the constant.
      def read_only(owner, name)
        return owner.const_get(name, false) if owner.const_defined?(name, false)

        context.memo([owner, name]) do
          built = Ractor.make_shareable(yield)
          owner.const_set(name, built) if main_ractor?
          built
        end
      end

      # Raises MainRactorRequiredError unless this is the Ractor that loaded the
      # gem: `what` cannot run elsewhere, for the reason `because` names. The
      # magnus native lane needs neither bindata nor Fiddle to parse, so that is
      # the lane a worker Ractor parses on.
      def require_main_ractor!(what, because: BINDATA_CLASS_STATE)
        return if main_ractor?

        raise MainRactorRequiredError,
              "#{what} runs only in the Ractor that loaded the gem, because #{because}. " \
              "A worker Ractor parses on the magnus native lane; read in the main Ractor otherwise"
      end

      def backend
        Backend.resolved
      end

      def parse(bytes)
        Backend.parse(bytes)
      end

      def parse_file(path)
        parse(File.read(path, mode: "rb"))
      end

      def serialize(metafile, canonical: false)
        Backend.serialize(metafile, canonical: canonical)
      end

      def serialize_file(metafile, path, canonical: false)
        File.binwrite(path, serialize(metafile, canonical: canonical))
      end

      def detect_format(bytes)
        case Detector.call(bytes)
        when :wmf_apm, :wmf_standard then :wmf
        when :emf then :emf
        end
      end
    end

    # Eager-load the shared bindata primitives so that BinData::RegisteredClasses
    # knows about `rectl`, `point_l`, `color_ref`, etc. before any record class
    # is autoloaded. Referencing the constant triggers the autoload of
    # emf/binary/types, which calls register() for each primitive.
    Binary::Types
  end
end
