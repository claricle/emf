# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rubocop/rake_task"

RSpec::Core::RakeTask.new(:spec)
RuboCop::RakeTask.new

task default: %i[spec rubocop]

namespace :coverage do
  desc "Write per-format record coverage counters to coverage.json"
  task :records do
    require "open3"
    output, status = Open3.capture2(RbConfig.ruby, File.expand_path("script/record_coverage", __dir__), "--json")
    abort "Record coverage check failed" unless status.success?

    File.write("coverage.json", output)
  end
end
