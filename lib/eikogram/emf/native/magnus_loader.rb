# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # The magnus lane: the Loader contract the Adapter and the hydrators call —
      # document, snapshot, record_bytes and the WMF entry points — over
      # Eikogram::Emf::NativeEngine's document ids instead of Fiddle handles, plus the EMF+
      # snapshot EmfPlusStream reads (EmfPlusLoader's on the Fiddle lane). The
      # engine wraps the same framing core the Fiddle lane dlopens, so the snapshot
      # bytes the hydrators decode are the same; only the transport differs.
      #
      # The engine reports every failure as [status, payload, detail] instead of
      # raising, where detail is an Eikogram::Emf::NativeEngine::Detail value object (its
      # message and, for a resource failure, resource, limit and actual
      # accessors), so this class owns the mapping onto the gem's error contract —
      # the same status table Eikogram::Emf::Native::Loader uses.
      class MagnusLoader
        STATUS_ERRORS = { 2 => FormatError, 4 => SerializeError }.freeze
        RESOURCE_FAILURE = 3

        def initialize(engine)
          @engine = engine
        end

        # Yields a document id; the document is released however the block ends.
        def document(bytes)
          id = checked { @engine.parse_document(bytes.b) }
          yield id
        ensure
          @engine.document_free(id) if id
        end

        def snapshot(document)
          checked { @engine.document_snapshot_v3(document) }
        end

        def record_bytes(document, index)
          checked { @engine.record_bytes(document, index) }
        end

        # The nested EMF+ snapshot (EPSN, emf-plus-snapshot-v1.md) for the EMF file
        # `bytes`, framed and typed exactly as the Fiddle lane's EmfPlusLoader asks
        # for it: the same call, version 2, over a document of the same bytes.
        def emf_plus_snapshot(bytes)
          document(bytes) { |document| checked { @engine.emf_plus_snapshot(document) } }
        end

        # Yields a WMF document id, released however the block ends.
        def wmf_document(bytes)
          id = checked { @engine.wmf_parse_document(bytes.b) }
          yield id
        ensure
          @engine.document_free(id) if id
        end

        def wmf_snapshot(document)
          checked { @engine.wmf_snapshot(document) }
        end

        # The first phase of the Ruby WMF contract that rejects `bytes` (WMFR v1).
        def wmf_rejection(bytes, max_input_bytes, max_records)
          checked { @engine.wmf_rejection(bytes.b, max_input_bytes, max_records) }
        end

        private

        def checked
          status, payload, detail = yield
          raise failure(status, detail) unless status.zero?

          payload
        end

        def failure(status, detail)
          return resource_failure(detail) if status == RESOURCE_FAILURE && detail

          STATUS_ERRORS.fetch(status, Error).new(detail&.message.to_s)
        end

        # A resource failure carries the structured detail (which limit, how much was
        # asked for); without it the status and message are all the lane can report.
        def resource_failure(detail)
          resource = detail.resource
          return FormatError.new(detail.message.to_s) unless resource

          ResourceLimitError.new(resource: resource, limit: detail.limit, actual: detail.actual)
        end
      end
    end
  end
end
