# frozen_string_literal: true

require "json"
require "eikogram/emf/capability"

module Eikogram
  module Emf
    # Public entry point for asking, before converting, which records of a
    # metafile are dropped or approximated for a target.
    #
    #   report = Eikogram::Emf::Lossiness.report(Eikogram::Emf.parse_file(path), target: :svg)
    #   report.entries.first.status # => "approximate"
    #   report.to_h                 # stable key order
    #   report.to_json              # deterministic JSON of #to_h
    #
    # Each entry carries index (its zero-based position in the report, which is
    # file order and so stays meaningful when offset is nil, as for EMF+ records of
    # a hand-built metafile), format, record (type name), offset, status, reason
    # and source, from the capability ledger. +target+ is :svg or :raster.
    module Lossiness
      Entry = Struct.new(:index, :format, :record, :offset, :status, :reason, :source, keyword_init: true)

      # A capability report whose entries are numbered.
      class Report
        attr_reader :target, :format, :entries, :totals

        def initialize(base)
          @target = base.target
          @format = base.format
          @totals = base.totals
          @entries = base.entries.each_with_index.map do |entry, index|
            Entry.new(index: index, **entry.to_h).freeze
          end.freeze
          freeze
        end

        # Key order: target, format, totals, entries; entry keys follow Entry.
        def to_h
          { target: target, format: format, totals: totals.dup, entries: entries.map(&:to_h) }
        end

        def to_json(*)
          JSON.generate(to_h)
        end
      end

      def self.report(metafile, target:)
        Report.new(Capability::Report.call(metafile, target: target))
      end
    end
  end
end
