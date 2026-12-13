# frozen_string_literal: true

module Emf
  module Native
    class Unavailable < Error; end

    def self.backend
      require_relative "native/library_path"
      path = LibraryPath.new.call
      raise Unavailable, "native backend is not installed (set EMF_NATIVE_LIBRARY)" if path.nil? || path.empty?

      require_relative "native/abi"
      backend_for(Abi.detect(path), path)
    rescue LoadError => e
      raise Unavailable, "native backend dependencies could not load: #{e.message}"
    end

    # The binding for the ABI the installed library exports.
    def self.backend_for(abi, path)
      case abi
      when Abi::SNAPSHOT then snapshot_backend(path)
      when Abi::RECORDS then record_backend(path)
      else raise Unavailable, "native backend library has an unrecognised ABI (#{path}): #{Abi.missing_markers(path).join('; ')}"
      end
    end

    def self.snapshot_backend(path)
      require_relative "native/loader"
      require_relative "native/snapshot"
      require_relative "native/header"
      require_relative "native/hydrator"
      require_relative "native/header_errors"
      require_relative "native/diagnostic_contract"
      Adapter.new(Loader.new(path))
    end

    def self.record_backend(path)
      require_relative "native/record_library"
      require_relative "native/record_adapter"
      RecordAdapter.new(RecordLibrary.new(path))
    end
    private_class_method :backend_for, :snapshot_backend, :record_backend

    # The snapshot ABI: the library decodes the whole document and hands over
    # one typed snapshot, which the hydrator turns into the model.
    class Adapter
      def initialize(loader)
        @loader = loader
      end

      def parse(bytes)
        input = bytes.b
        ResourceLimits.preflight(input)
        return parse_wmf(input) if %i[wmf_apm wmf_standard].include?(Detector.call(input))

        parse_emf(input)
      rescue FormatError, ParseError => e
        raise ParseEvidenceBuilder.attach(e, input)
      end

      def parse_emf(input)
        @loader.document(input) do |document|
          snapshot = Snapshot.new(@loader.snapshot(document))
          DiagnosticContract.new(snapshot, input).call(Hydrator.new(snapshot, input).call)
        end
      rescue FormatError => e
        raise HeaderErrors.translate(e, input)
      end

      def parse_wmf(input)
        require_relative "native/wmf_hydrator"
        WmfHydrator.parse(@loader, input)
      end

      def serialize(metafile)
        case metafile.format
        when :emf, :emf_plus then Emr::Serializer.call(metafile)
        when :wmf then Wmf::Serializer.call(metafile)
        else raise SerializeError, "native backend cannot serialize #{metafile.format.inspect}"
        end
      end
    end
  end
end
