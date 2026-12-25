# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      class Unavailable < Error; end

      autoload :Engine, "eikogram/emf/native/engine"
      autoload :MagnusLoader, "eikogram/emf/native/magnus_loader"
      autoload :FieldTables, "eikogram/emf/native/field_tables"

      # Whether a worker Ractor can load a file: from Ruby 3.4 on, `require` on a
      # worker runs the file in the main Ractor (the release that also gave a
      # Ractor its own storage, which is how Eikogram::Emf.context tells the
      # versions apart); before it, require raises Ractor::IsolationError on
      # RubyGems' activation monitor, so a worker there may only use a lane the
      # main Ractor has already loaded.
      WORKER_CAN_LOAD = Ractor.current.respond_to?(:[])
      private_constant :WORKER_CAN_LOAD

      def self.backend
        magnus_backend || fiddle_backend
      end

      def self.fiddle_backend
        # Fiddle is not Ractor-safe: dlopen, and every call through the handle,
        # raise Ractor::UnsafeError outside the main Ractor. The magnus extension
        # is the lane a worker Ractor parses on.
        Eikogram::Emf.require_main_ractor!("the Fiddle lane", because: "Fiddle is not Ractor-safe")

        load_lane_file("native/library_path")
        path = LibraryPath.new.call
        raise Unavailable, "native backend is not installed (set EMF_NATIVE_LIBRARY)" if path.nil? || path.empty?

        load_lane_file("native/abi")
        backend_for(Abi.detect(path), path)
      rescue LoadError => e
        raise Unavailable, "native backend dependencies could not load: #{e.message}"
      end

      # The binding for the ABI the installed library exports.
      def self.backend_for(abi, path)
        return magnus_backend if magnus_backend

        case abi
        when Abi::SNAPSHOT then snapshot_backend(path)
        when Abi::RECORDS then record_backend(path)
        else raise Unavailable, "native backend library has an unrecognised ABI (#{path}): #{Abi.missing_markers(path).join('; ')}"
        end
      end

      # The in-gem magnus extension, when compiled and switched on: the same
      # framing core as the platform library, without a dlopen or a platform
      # manifest. Absent or opted out (EMF_NATIVE=0, EMF_PURE_RUBY=1) leaves
      # the ABI lanes to answer.
      def self.magnus_backend
        load_lane_file("native/engine")
        load_lane_file("native/magnus_loader")
        engine = Engine.resolve
        require_hydrators
        Adapter.new(MagnusLoader.new(engine))
      rescue Unavailable, LoadError
        nil
      end

      def self.snapshot_backend(path)
        load_lane_file("native/loader")
        require_hydrators
        Adapter.new(Loader.new(path))
      rescue LoadError => e
        raise Unavailable, "native backend dependencies could not load: #{e.message}"
      end

      # The Adapter's own dependencies: they decode a snapshot, so both lanes load
      # them, and only once a native lane is about to answer. The WMF hydrator is
      # one of them: a lane file loads where the lane loads, never per parse.
      def self.require_hydrators
        load_lane_file("native/snapshot")
        load_lane_file("native/header")
        load_lane_file("native/hydrator")
        load_lane_file("native/header_errors")
        load_lane_file("native/diagnostic_contract")
        load_lane_file("native/wmf_hydrator")
      rescue LoadError => e
        raise Unavailable, "native backend dependencies could not load: #{e.message}"
      end

      def self.record_backend(path)
        load_lane_file("native/record_library")
        load_lane_file("native/record_adapter")
        RecordAdapter.new(RecordLibrary.new(path))
      end
      private_class_method :backend_for, :snapshot_backend, :record_backend

      # `require_relative` for a file of this lane. The main Ractor loads it, and
      # so does a worker on Ruby 3.4+; on an older Ruby a worker cannot load at
      # all, so it finds the file loaded or fails on the constant it names.
      def self.load_lane_file(path)
        return if !Eikogram::Emf.main_ractor? && !WORKER_CAN_LOAD

        require_relative path
      end
      private_class_method :load_lane_file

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
          WmfHydrator.parse(@loader, input)
        end

        def serialize(metafile, canonical: false)
          case metafile.format
          when :emf, :emf_plus then Emr::Serializer.call(metafile, canonical: canonical)
          when :wmf then Wmf::Serializer.call(metafile, canonical: canonical)
          else raise SerializeError, "native backend cannot serialize #{metafile.format.inspect}"
          end
        end
      end
    end
  end
end
