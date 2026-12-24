# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rubocop/rake_task"
import "lib/tasks/coverage.rake"

# The in-gem Rust extension (ext/emf_native): rake-compiler drives the compile and
# stages the bundle into lib/eikogram/emf, where Eikogram::Emf::Native::Engine probes for it. It is a
# build-time concern, not a gemspec extension: the source gem keeps installing with
# no toolchain, no network and no compiled code (its native lane stays the prebuilt
# platform library), so rb_sys and rake-compiler live in the Gemfile's development
# group. Without them (a plain `rake` outside the bundle) the task is unavailable
# and the gem still parses on the Fiddle lane or the Ruby parser.
begin
  require "rb_sys/extensiontask"
  gemspec = Gem::Specification.load("eikogram-emf.gemspec")
  RbSys::ExtensionTask.new("emf_native", gemspec) do |ext|
    ext.lib_dir = "lib/eikogram/emf"
  end
rescue LoadError
  # rb_sys absent: the extension task is unavailable; everything else works.
end

RSpec::Core::RakeTask.new(:spec)
RuboCop::RakeTask.new

namespace :coverage do
  desc "Print per-format record coverage as JSON on stdout (markdown summary on stderr)"
  task :report do
    $LOAD_PATH.unshift File.expand_path("lib", __dir__)
    require "eikogram/emf"
    report = Eikogram::Emf::Coverage.report
    puts Eikogram::Emf::Coverage.json_report(report)
    warn Eikogram::Emf::Coverage.to_markdown(report)
  end
end

task default: %i[spec rubocop]
