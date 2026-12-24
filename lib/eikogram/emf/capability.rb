# frozen_string_literal: true

module Eikogram
  module Emf
    # Conversion coverage by short record class name, or by feature name.
    #   Eikogram::Emf::Capability.lookup(:emf, :BitBlt, :svg)
    #   Eikogram::Emf::Capability.lookup(:features, "emf.BitBlt.0x00CC0020", :raster)
    class Capability
      PATH = File.expand_path("capability/ledger.yml", __dir__).freeze
      GROUPS = %w[wmf emf emf_plus features].freeze
      TARGETS = %w[svg raster].freeze
      STATUSES = %w[dropped approximate full].freeze

      def self.load(path = PATH)
        # Match Manifest's deferred load because native extension load order matters.
        require "yeptris/psych"
        source = File.read(path, encoding: "bom|utf-8")
        new(Yeptris::Psych.safe_load(source, permitted_classes: [], aliases: false))
      rescue Yeptris::Psych::Error => e
        raise ArgumentError, "invalid capability ledger: #{e.message}"
      end

      autoload :Report, "eikogram/emf/capability/report"

      # The shipped ledger, loaded once.
      # GLOBAL READ-ONLY: the ledger is data, so it is built once, deep-frozen
      # and shared with every Ractor.
      def self.default
        Eikogram::Emf.read_only(self, :DEFAULT) { load }
      end

      def self.lookup(group, name, target)
        default.lookup(group, name, target)
      end

      def initialize(data)
        @entries = data.fetch("entries", nil) if data.is_a?(Hash)
        unless @entries.is_a?(Hash) && @entries.keys.sort_by(&:to_s) == GROUPS.sort
          raise ArgumentError, "capability ledger must contain #{GROUPS.join(', ')} entries"
        end

        @entries.each { |group, entries| validate_group(group, entries) }
      end
      private_class_method :new

      def lookup(group, name, target)
        @entries.fetch(group.to_s).dig(name.to_s, target.to_s)
      end

      private

      def validate_group(group, entries)
        raise ArgumentError, "#{group}: expected a nonempty mapping" unless entries.is_a?(Hash) && !entries.empty?

        entries.each do |name, entry|
          label = "#{group}.#{name}"
          unless text?(name) && entry.is_a?(Hash) && entry.keys.sort_by(&:to_s) == TARGETS.sort
            raise ArgumentError, "#{label}: expected svg and raster targets"
          end

          entry.each do |target, result|
            validate_result("#{label}.#{target}", result)
            result.each_value(&:freeze)
            result.freeze
          end
          validate_raster(label, entry.fetch("svg"), entry.fetch("raster"))
        end
      end

      def validate_result(label, result)
        return if result.is_a?(Hash) && (result.keys - %w[status reason source]).empty? &&
                  STATUSES.include?(result["status"]) && text?(result["reason"]) && (!result.key?("source") || text?(result["source"]))

        raise ArgumentError, "#{label}: expected a valid status and nonempty reason"
      end

      def validate_raster(label, svg, raster)
        svg_rank = STATUSES.index(svg.fetch("status"))
        raster_rank = STATUSES.index(raster.fetch("status"))
        raise ArgumentError, "#{label}: raster cannot improve SVG status" if raster_rank > svg_rank
        return if raster_rank == svg_rank || raster.key?("source")

        raise ArgumentError, "#{label}: raster downgrade requires a source"
      end

      def text?(value)
        value.is_a?(String) && !value.strip.empty?
      end
    end
  end
end
