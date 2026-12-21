# frozen_string_literal: true

require "delegate"
require "json"
require "emf/capability"

module Emf
  # Public entry point for asking, before converting, which records of a
  # metafile are dropped or approximated for a target.
  #
  #   report = Emf::Lossiness.report(Emf.parse_file(path), target: :svg)
  #   report.entries.first.status # => "approximate"
  #   report.to_h                 # stable key order, see Capability::Report
  #   report.to_json              # deterministic JSON of #to_h
  #
  # Entries carry record (type name), offset, status and reason (plus format and
  # source) from the capability ledger. +target+ is :svg or :raster.
  module Lossiness
    # Adds #to_json to the frozen capability report without changing it.
    class Report < SimpleDelegator
      def to_json(*)
        JSON.generate(to_h)
      end
    end

    def self.report(metafile, target:)
      Report.new(Capability::Report.call(metafile, target: target))
    end
  end
end
