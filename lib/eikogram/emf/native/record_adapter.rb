# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # The backend over the record ABI of emf-rs: the library frames the records
      # of an EMF or EMF+ file, and Ruby reads each one with the readers the Ruby
      # backend uses. The model, its errors and its diagnostics are therefore
      # those of a Ruby parse.
      #
      # What the ABI does not carry, Ruby keeps:
      #
      # * Decoded fields. A record crosses as its type, its size and its parameter
      #   bytes, so reading a record's fields stays in Ruby, and that is most of
      #   what a parse costs.
      # * Recovery. The framer is strict: a truncated record, a size that is not a
      #   multiple of four, a malformed EMF+ comment or a header it rejects
      #   refuses the whole file, where the Ruby parser keeps the model and
      #   reports the defect in `errors`. The Ruby parser parses every input the
      #   framer refuses, so the outcome is the Ruby backend's either way.
      # * WMF files, which the Ruby parser parses, and serialization, which the
      #   Ruby writers do for every backend.
      class RecordAdapter
        def initialize(library)
          @library = library
        end

        def parse(bytes)
          # Every record is read with the Ruby backend's BinData readers, so this
          # lane is the main Ractor's: a worker Ractor parses on the snapshot ABI.
          Eikogram::Emf.require_main_ractor!("the record ABI lane")
          deferred = ResourceLimits.preflight(bytes, defer: true)
          case Detector.call(bytes)
          when :wmf_apm, :wmf_standard then Wmf::Parser.call(bytes)
          when :emf then parse_emf(bytes, deferred)
          end
        rescue FormatError, ParseError => e
          raise ParseEvidenceBuilder.attach(e, bytes)
        end

        def serialize(metafile, canonical: false)
          case metafile.format
          when :emf, :emf_plus then Emr::Serializer.call(metafile, canonical: canonical)
          when :wmf then Wmf::Serializer.call(metafile, canonical: canonical)
          else raise SerializeError, "unknown format: #{metafile.format.inspect}"
          end
        end

        private

        def parse_emf(bytes, deferred)
          @library.document(bytes) do |handle|
            return Emr::Parser.call_framed(bytes, @library.frames(handle), deferred_admission: deferred)
          end
        rescue RecordLibrary::Refused
          Emr::Parser.call(bytes, deferred_admission: deferred)
        end
      end
    end
  end
end
