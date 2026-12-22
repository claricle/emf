# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("lib", __dir__))
require "eikogram/emf/version"

Gem::Specification.new do |spec|
  spec.name = "eikogram-emf"
  spec.version = Eikogram::Emf::VERSION
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "Parser for WMF, EMF, and EMF+ metafiles, with an optional native backend (vendored emf-rs lineage, see README)."
  spec.description = "Parser for Windows Metafile (WMF), Enhanced Metafile (EMF), " \
                     "and EMF+ binary formats, in Ruby with an optional native backend (vendored emf-rs lineage for " \
                     "the snapshot ABI binding and the magnus lane, eikogram/eikogram-emf for the record ABI " \
                     "binding; see README). Produces an OOP domain model that downstream " \
                     "gems (such as eikogram-emfsvg) consume."
  spec.homepage = "https://github.com/eikogram/eikogram-emf-ruby"
  spec.license = "BSD-3-Clause"
  spec.required_ruby_version = ">= 3.1.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.adoc"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.glob("lib/**/*.rb") + Dir.glob("lib/eikogram/emf/conformance/manifest/*.yml") +
               %w[lib/eikogram/emf/capability/ledger.yml README.adoc LICENSE.txt]
  spec.bindir = "exe"
  spec.executables = %w[eikogram-emf]
  spec.require_paths = %w[lib]

  spec.add_dependency "bindata", "~> 3.0.1"
  spec.add_dependency "yeptris", "~> 0.6.36"
end
