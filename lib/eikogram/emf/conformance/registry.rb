# frozen_string_literal: true

module Eikogram
  module Emf
    module Conformance
      # Ordered rule set. Rule files under conformance/rules/*.rb register
      # themselves on load:
      #
      #   Eikogram::Emf::Conformance::Registry.loading.register(
      #     id: "wmf.header.size", formats: [:wmf], citation: "MS-WMF 2.3.2.2",
      #     kind: :header_size, severity: :error, tolerant_reason: nil
      #   ) { |context| [{ message: "...", offset: 0 }] }
      class Registry
        # GLOBAL READ-ONLY: the frozen path is readable from every Ractor.
        RULES_DIR = File.join(__dir__, "rules").freeze

        include Enumerable

        def initialize
          @rules = {}
          @loaded_files = []
        end

        def register(id:, formats:, citation:, kind:, severity: :error, tolerant_reason: nil, &check)
          raise ArgumentError, "rule #{id} needs a check block" unless check
          raise ArgumentError, "rule #{id} already registered" if @rules.key?(id)

          @rules[id] = Rule.new(id: id, formats: Array(formats), citation: citation, kind: kind,
                                severity: severity, tolerant_reason: tolerant_reason, check: check)
        end

        def each(&) = @rules.each_value(&)

        def loaded(file) = @loaded_files << File.expand_path(file)

        def loaded?(file) = @loaded_files.include?(File.expand_path(file))

        def [](id) = @rules[id]

        def rules_for(format) = select { |rule| rule.applies_to?(format) }

        # The rule's `formats.first` names its family in diagnostics (:emf, :emf_plus, :wmf).
        # The registry of the current Ractor, holding every rule file. Loading it
        # requires every rules/*.rb file, so a new family file is picked up
        # without editing any list.
        #
        # CONTEXT: loading the rule files makes a Rule per check block, and a
        # block belongs to the Ractor that created it, so each Ractor loads its
        # own registry (under its own lock).
        def self.default
          Eikogram::Emf.context.memo(:conformance_registry) { load_from(RULES_DIR) }
        end

        # A new registry holding every rule file found directly in `directory`.
        #
        # The registry being loaded into is thread-local state (the rule files
        # register while they are `load`ed on this thread), which is per Ractor
        # in a worker Ractor too.
        def self.load_from(directory)
          new.tap do |registry|
            Thread.current[:emf_conformance_registry] = registry
            Dir[File.join(directory, "*.rb")].each do |file|
              load file
              registry.loaded(file)
              # Mark it loaded, so a later `require` of the same file does not run it a second time.
              # $LOADED_FEATURES belongs to the main Ractor.
              $LOADED_FEATURES << File.expand_path(file) if directory == RULES_DIR && Eikogram::Emf.main_ractor?
            end
          ensure
            Thread.current[:emf_conformance_registry] = nil
          end
        end

        # The registry rule files register into while they load.
        def self.loading = Thread.current[:emf_conformance_registry] || default

        # Every rule file starts with `return if Registry.loaded_elsewhere?(__FILE__)`. Inside load_from it is false and the
        # file runs. Required directly, the default registry loads it (once) and the direct run stops before registering.
        def self.loaded_elsewhere?(file)
          return false if Thread.current[:emf_conformance_registry]

          default.loaded?(file)
        end
      end
    end
  end
end
