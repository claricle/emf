# frozen_string_literal: true

module Eikogram
  module Emf
    module Backend
      module Ruby
        class << self
          # The pure-Ruby backend reads every record as a BinData wire, so it is
          # the main Ractor's: a worker Ractor parses on the native backend.
          def parse(bytes)
            Eikogram::Emf.require_main_ractor!("the pure-Ruby parser")
            deferred = ResourceLimits.preflight(bytes, defer: true)
            case Detector.call(bytes)
            when :wmf_apm, :wmf_standard then Wmf::Parser.call(bytes)
            when :emf then Emr::Parser.call(bytes, deferred_admission: deferred)
            end
          rescue FormatError, ParseError => e
            raise ParseEvidenceBuilder.attach(e, bytes)
          end

          def serialize(metafile, canonical: false)
            case metafile.format
            when :wmf then Wmf::Serializer.call(metafile, canonical: canonical)
            when :emf, :emf_plus then Emr::Serializer.call(metafile, canonical: canonical)
            else raise SerializeError, "unknown format: #{metafile.format.inspect}"
            end
          end
        end
      end
      private_constant :Ruby

      class << self
        def resolved
          selected.equal?(Ruby) ? :ruby : :native
        end

        def parse(bytes)
          selected.parse(bytes)
        end

        def serialize(metafile, canonical: false)
          selected.serialize(metafile, canonical: canonical)
        end

        private

        def selected
          override = ENV.fetch("EMF_BACKEND", "auto")
          # The whole-gem kill switch, under `auto` only: an explicit backend choice
          # stays authoritative.
          override = "ruby" if override == "auto" && ENV["EMF_PURE_RUBY"] == "1"
          case override
          when "ruby" then Ruby
          when "auto" then native_or_ruby
          when "native" then Native.backend
          else raise ArgumentError, "invalid EMF_BACKEND: #{override.inspect} (expected auto, ruby, or native)"
          end
        end

        def native_or_ruby
          Native.backend
        rescue Native::Unavailable
          Ruby
        end
      end
    end
  end
end
