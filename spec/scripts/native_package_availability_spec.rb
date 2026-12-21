# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "rubygems/package"
require "tmpdir"

require "spec_helper"
require_relative "../support/runtime_dependency_packages"

RSpec.describe "native availability matrix against an installed platform gem" do
  include RuntimeDependencyPackages

  root = File.expand_path("../..", __dir__)
  on_path = ->(tool) { ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, tool)) } }
  library_glob = "emf-rs/target/release/{libeikogram_emf_ffi.so,libeikogram_emf_ffi.dylib,eikogram_emf_ffi.dll}"
  library = ENV["EMF_REAL_LIBRARY"] || Dir.glob(File.join(root, library_glob)).first
  toolchain = on_path.call("rustc") && on_path.call("cargo")
  compiler = %w[cc clang gcc].any?(&on_path) && !Gem.win_platform?
  fixture = File.join(root, "spec/fixtures/emf/test-000.emf")

  before(:all) do
    skip "set EMF_REAL_LIBRARY (or build eikogram-emf-ffi) and have rustc and cargo on PATH" unless library && toolchain

    @tmp = Dir.mktmpdir("emf-availability-spec")
    gems = File.join(@tmp, "gems")
    build = lambda do |*args|
      _o, e, s = Open3.capture3(RbConfig.ruby, File.join(root, "script/build_native_gem"), "--output", gems, *args)
      raise "build failed: #{e}" unless s.success?
    end
    build.call("--platform", Gem::Platform.local.to_s, "--library", library, "--abi-version", "1",
               "--target", `rustc -vV`[/^host: (.+)$/, 1], "--revision", "a" * 40)
    @home = File.join(@tmp, "home")
    env = isolated_env
    stage_runtime_dependencies(gems)
    out, status = Open3.capture2e(env, RbConfig.ruby, "-rrubygems/gem_runner", "-e", "Gem::GemRunner.new.run(ARGV)",
                                  "install", *Dir.glob(File.join(gems, "eikogram-emf-*.gem")), "--local", "--no-document", chdir: gems)
    raise "install failed: #{out}" unless status.success?

    @out, @err, @status = run_matrix(root, library, fixture)
  end

  after(:all) { FileUtils.rm_rf(@tmp) if @tmp }

  def isolated_env
    %w[RUBYOPT RUBYLIB BUNDLE_GEMFILE BUNDLE_BIN_PATH BUNDLER_SETUP].to_h { |name| [name, nil] }
                                                                    .merge("GEM_HOME" => @home, "GEM_PATH" => @home)
  end

  def run_matrix(root, library_path, fixture)
    Open3.capture3(isolated_env, RbConfig.ruby, File.join(root, "script/platform_probe/availability_matrix.rb"),
                   "--library", library_path, "--fixture", fixture)
  end

  def rows(out) = out.lines.grep(%r{\Aavailability \S+/\w+=}).map { |line| line.delete_prefix("availability ").strip }

  it "falls back to Ruby in auto mode and reports a load error in native mode for each availability failure" do
    expected = %w[missing_library corrupt_library wrong_architecture missing_fiddle]
    expected += %w[missing_dependent_library wrong_abi_version] if compiler
    expect([@status.exitstatus, @err]).to eq([0, ""])
    expect(rows(@out)).to include(*expected.flat_map do |name|
      ["#{name}/auto=ruby", "#{name}/native=none Eikogram::Emf::Native::Unavailable"]
    end)
  end

  it "serves a working library natively in both modes" do
    expect(rows(@out)).to include("working_library/auto=native", "working_library/native=native")
  end

  it "leaves malformed input to the native parser without a hidden Ruby fallback" do
    expect(rows(@out)).to include("malformed_garbage/auto=native Eikogram::Emf::FormatError", "malformed_truncated/auto=native Eikogram::Emf::FormatError")
  end

  it "selects the bundled library by discovery in both modes when no override is set" do
    expect(rows(@out)).to include("library_not_configured/auto=native", "library_not_configured/native=native")
  end

  it "refuses a damaged installed manifest or library: Ruby in auto mode, Unavailable when native is forced" do
    names = %w[installed_checksum_mismatch installed_abi_mismatch installed_platform_mismatch installed_library_missing]
    expect(rows(@out)).to include(*names.flat_map do |name|
      ["#{name}/auto=ruby", "#{name}/native=none Eikogram::Emf::Native::Unavailable"]
    end)
  end

  it "fails when the library under test does not load" do
    broken = File.join(@tmp, "broken#{File.extname(library)}")
    File.binwrite(broken, File.binread(library)[0, 4096])
    out, err, status = run_matrix(root, broken, fixture)
    expect(status.exitstatus).to eq(1)
    expect(err).to include("MISMATCH working_library/native")
    expect(out).to include("availability matrix FAILED")
  end
end
