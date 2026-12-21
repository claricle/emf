# frozen_string_literal: true

module Eikogram
  module Emf
    # Conformance lens: checks a parsed metafile against the Microsoft specs and
    # reports structured diagnostics in svg_conform's report shape.
    #
    #   Eikogram::Emf::Conformance.check("file.emf", profile: :tolerant).to_h
    #
    # Rules read only the public model API (records, wire fields, Metafile#errors,
    # Metafile#emf_plus_stream); they never touch a backend-specific class.
    module Conformance
      autoload :Diagnostic, "eikogram/emf/conformance/diagnostic"
      autoload :Report, "eikogram/emf/conformance/report"
      autoload :Profile, "eikogram/emf/conformance/profile"
      autoload :Rule, "eikogram/emf/conformance/rule"
      autoload :Registry, "eikogram/emf/conformance/registry"
      autoload :Context, "eikogram/emf/conformance/context"
      autoload :Runner, "eikogram/emf/conformance/runner"
      autoload :RecordTypes, "eikogram/emf/conformance/record_types"
      autoload :Manifest, "eikogram/emf/conformance/manifest"
      autoload :TernaryRasterOperations, "eikogram/emf/conformance/ternary_raster_operations"

      # @param input [String, Pathname, Eikogram::Emf::Model::Metafile] a file path, raw bytes or a parsed metafile
      # @param profile [Symbol] :strict (spec-conformant only) or :tolerant (accepts the real-world corpus)
      # @param registry [Registry] rule set; defaults to every rule file under conformance/rules
      # @return [Report]
      def self.check(input, profile: :strict, registry: Registry.default, now: Time.now)
        Runner.new(Profile.fetch(profile), registry).call(input, now: now)
      end
    end
  end
end
