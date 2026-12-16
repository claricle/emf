# frozen_string_literal: true

require_relative "../emf/coverage"

namespace :coverage do
  desc "Write Ruby record coverage JSON (CORPUS=directory, OUTPUT=file; default stdout)"
  task :records do
    corpus = ENV.fetch("CORPUS", "spec/fixtures")
    paths = Dir.glob(File.join(corpus, "**", "*.{emf,wmf}"), File::FNM_CASEFOLD).sort
    abort "No EMF/WMF files found in #{corpus}" if paths.empty?

    counter = Emf::Coverage::Counter.new
    paths.each do |path|
      counter.add(Emf::Coverage.parse_file(path))
    rescue Emf::Error => e
      warn "Skipping #{path}: #{e.message}"
    end
    json = "#{counter.to_json}\n"
    ENV["OUTPUT"] ? File.write(ENV.fetch("OUTPUT"), json) : $stdout.write(json)
  end
end
