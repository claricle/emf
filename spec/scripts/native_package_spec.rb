# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "rubygems/package"
require "tmpdir"

require "spec_helper"
require_relative "../support/runtime_dependency_packages"

RSpec.describe "native gem packaging scripts" do
  include RuntimeDependencyPackages

  root = File.expand_path("../..", __dir__)
  probe = File.join(root, "script/platform_probe/hello")
  library_name = case RbConfig::CONFIG["host_os"]
                 when /darwin/ then "libemf_probe_hello.dylib"
                 when /mingw|mswin/ then "emf_probe_hello.dll"
                 else "libemf_probe_hello.so"
                 end
  cargo = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, "cargo")) }

  before(:all) do
    skip "cargo is not on PATH; the probe library cannot be built" unless cargo

    @tmp = Dir.mktmpdir("emf-native-package")
    target = File.join(@tmp, "target")
    _out, status = Open3.capture2e({ "CARGO_TARGET_DIR" => target }, "cargo", "build", "--locked", "--release", chdir: probe)
    raise "probe build failed" unless status.success?

    @library = File.join(target, "release", library_name)
    @platform = Gem::Platform.local.to_s
    @target = `rustc -vV`[/^host: (.+)$/, 1]
    @revision = "a" * 40
    @good = File.join(@tmp, "good")
    script = ->(name, *args) { Open3.capture3(RbConfig.ruby, File.join(root, "script", name), *args) }
    native = ["--library", @library, "--abi-version", "1", "--target", @target, "--revision", @revision]
    [[@platform, *native], ["ruby"]].each do |platform, *rest|
      _o, e, s = script.call("build_native_gem", "--platform", platform, "--output", @good, *rest)
      raise "build failed: #{e}" unless s.success?
    end
  end

  after(:all) { FileUtils.rm_rf(@tmp) if @tmp }

  let(:script) { ->(name, *args) { Open3.capture3(RbConfig.ruby, File.join(root, "script", name), *args) } }
  let(:platform_gem) { Dir.glob(File.join(@good, "*-#{@platform}.gem")).first }
  let(:ruby_gem) { Dir.glob(File.join(@good, "eikogram-emf-*.gem")).find { |path| path != platform_gem } }
  let(:rebuild) do
    lambda do |gem_path, &tamper|
      out = Dir.mktmpdir("emf-tampered", @tmp)
      Dir.mktmpdir("emf-extract", @tmp) do |dir|
        package = Gem::Package.new(gem_path)
        package.extract_files(dir)
        spec = package.spec
        tamper.call(dir, spec)
        Dir.chdir(dir) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(spec, true) } }
        FileUtils.mv(Dir.glob(File.join(dir, "*.gem")), out)
      end
      out
    end
  end
  let(:provenance) do
    lambda do |gem_path|
      Dir.mktmpdir("emf-provenance", @tmp) do |dir|
        Gem::Package.new(gem_path).extract_files(dir)
        JSON.parse(File.read(File.join(dir, "lib/eikogram/emf/native/provenance.json")))
      end
    end
  end
  let(:check) { ->(dir) { script.call("check_native_package", "--directory", dir) } }

  it "passes a platform gem and a source gem built from the probe library" do
    _out, err, status = check.call(@good)
    expect([status.exitstatus, err]).to eq([0, ""])
  end

  it "keeps the repository tree and the source gem free of native files" do
    names = Gem::Package.new(ruby_gem).contents
    expect(names.grep(/\.(so|dylib|dll)\z|Cargo|\.rs\z/)).to be_empty
    expect(Dir.glob(File.join(root, "lib/**/*.{so,dylib,dll}"))).to be_empty
  end

  it "records platform, library name, sha256 and ABI version for the platform gem" do
    Dir.mktmpdir("emf-manifest", @tmp) do |dir|
      Gem::Package.new(platform_gem).extract_files(dir)
      data = JSON.parse(File.read(File.join(dir, "lib/eikogram/emf/native/platforms.json")))
      expect(data).to include("platform" => @platform, "library" => library_name, "abi_version" => 1,
                              "sha256" => Digest::SHA256.file(@library).hexdigest)
    end
  end

  it "records provenance bound to the library, toolchain, Cargo.lock, revision and gem version" do
    data = provenance.call(platform_gem)
    expect(data).to include(
      "platform" => @platform, "target" => @target, "revision" => @revision, "gem_version" => Eikogram::Emf::VERSION,
      "library_sha256" => Digest::SHA256.file(@library).hexdigest,
      "rustc" => `rustc --version`.strip, "cargo" => `cargo --version`.strip,
      "cargo_lock_sha256" => Digest::SHA256.file(File.join(root, "emf-rs/Cargo.lock")).hexdigest,
      "crate_version" => File.read(File.join(root, "emf-rs/crates/eikogram-emf-ffi/Cargo.toml"))[/^version\s*=\s*"([^"]+)"/, 1]
    )
  end

  it "declares fiddle in the platform gem only, as a range that covers Ruby 3.1 to 4.0" do
    fiddle = ->(path) { Gem::Package.new(path).spec.runtime_dependencies.find { |d| d.name == "fiddle" } }
    requirement = fiddle.call(platform_gem)&.requirement
    expect(requirement).to eq(Gem::Requirement.new("~> 1.1"))
    expect(%w[1.1.0 1.1.6 1.1.8].map { |v| requirement.satisfied_by?(Gem::Version.new(v)) }).to all(be(true))
    expect(fiddle.call(ruby_gem)).to be_nil
  end

  it "installs the platform gem without compiling and loads it through Fiddle" do
    out, _err, status = script.call("native_install_smoke", "--directory", @good, "--platform", @platform,
                                    "--abi-symbol", "emf_probe_abi_version", "--require-native")
    expect([status.exitstatus, out]).to match([0, /reports ABI 1/])
  end

  it "names the real exported ABI symbol by default and reports a missing symbol as a failure" do
    _out, err, status = script.call("native_install_smoke", "--directory", @good, "--platform", @platform, "--require-native")
    expect([status.exitstatus, err]).to match([1, /native install smoke failed: .*does not export "emf_abi_version"/])
  end

  it "fails the install when dependencies must be resolved and bindata is not in the directory" do
    directory = Dir.mktmpdir("missing-bindata", @tmp)
    FileUtils.cp(Dir.glob(File.join(@good, "*.gem")), directory)
    stage_runtime_dependencies(directory)
    FileUtils.rm(Dir.glob(File.join(directory, "bindata-*.gem")))
    _out, err, status = script.call("native_install_smoke", "--directory", directory, "--platform", @platform,
                                    "--abi-symbol", "emf_probe_abi_version", "--require-native", "--resolve-dependencies")
    expect([status.exitstatus, err]).to match([1, /gem install failed.*bindata/m])
  end

  it "fails the smoke run when a compiler is on PATH and --forbid-compiler is given" do
    with_compiler = Dir.mktmpdir("emf-fake-cc", @tmp)
    FileUtils.touch(File.join(with_compiler, "cc"))
    File.chmod(0o755, File.join(with_compiler, "cc"))
    out, err, status = Open3.capture3({ "PATH" => with_compiler }, RbConfig.ruby, File.join(root, "script/native_install_smoke"),
                                      "--directory", @good, "--platform", @platform, "--forbid-compiler")
    expect([status.exitstatus, err, out]).to match([1, /compiler on PATH: cc/, ""])
  end

  it "finds a Windows compiler through PATHEXT when --forbid-compiler is given" do
    with_compiler = Dir.mktmpdir("emf-fake-gcc", @tmp)
    FileUtils.touch(File.join(with_compiler, "gcc.exe"))
    File.chmod(0o755, File.join(with_compiler, "gcc.exe"))
    out, err, status = Open3.capture3({ "PATH" => with_compiler, "PATHEXT" => ".exe" }, RbConfig.ruby,
                                      File.join(root, "script/native_install_smoke"),
                                      "--directory", @good, "--platform", @platform, "--forbid-compiler")
    expect([status.exitstatus, err, out]).to match([1, /compiler on PATH: gcc/, ""])
  end

  it "rejects a platform gem missing its library" do
    dir = rebuild.call(platform_gem) do |extracted, spec|
      FileUtils.rm(Dir.glob(File.join(extracted, "lib/eikogram/emf/native", spec.platform.to_s, "*")))
      spec.files -= spec.files.grep(/\.(so|dylib|dll)\z/)
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /expected exactly one native library, found 0/])
  end

  it "rejects a source gem containing a native library" do
    dir = rebuild.call(ruby_gem) do |extracted, spec|
      FileUtils.touch(File.join(extracted, "lib/stray.dylib"))
      spec.files += ["lib/stray.dylib"]
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, %r{source gem contains native library lib/stray.dylib}])
  end

  it "rejects a platform gem without the fiddle dependency" do
    dir = rebuild.call(platform_gem) { |_extracted, spec| spec.dependencies.reject! { |d| d.name == "fiddle" } }
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /does not depend on fiddle/])
  end

  it "rejects a platform gem whose sha256 does not match its library" do
    dir = rebuild.call(platform_gem) do |extracted, _spec|
      manifest = File.join(extracted, "lib/eikogram/emf/native/platforms.json")
      File.write(manifest, JSON.generate(JSON.parse(File.read(manifest)).merge("sha256" => "0" * 64)))
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /sha256 mismatch/])
  end

  it "rejects a platform gem whose provenance library hash does not match its library" do
    dir = rebuild.call(platform_gem) do |extracted, _spec|
      file = File.join(extracted, "lib/eikogram/emf/native/provenance.json")
      File.write(file, JSON.generate(JSON.parse(File.read(file)).merge("library_sha256" => "0" * 64)))
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /provenance.json library_sha256 0{64} != actual/])
  end

  it "rejects a platform gem whose provenance lacks a field" do
    dir = rebuild.call(platform_gem) do |extracted, _spec|
      file = File.join(extracted, "lib/eikogram/emf/native/provenance.json")
      File.write(file, JSON.generate(JSON.parse(File.read(file)).except("cargo_lock_sha256")))
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /provenance.json has no cargo_lock_sha256/])
  end

  it "rejects a platform gem without provenance.json" do
    dir = rebuild.call(platform_gem) do |extracted, spec|
      FileUtils.rm(File.join(extracted, "lib/eikogram/emf/native/provenance.json"))
      spec.files -= ["lib/eikogram/emf/native/provenance.json"]
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, %r{missing lib/eikogram/emf/native/provenance.json}])
  end

  it "rejects provenance bound to another gem version" do
    dir = rebuild.call(platform_gem) do |extracted, _spec|
      file = File.join(extracted, "lib/eikogram/emf/native/provenance.json")
      File.write(file, JSON.generate(JSON.parse(File.read(file)).merge("gem_version" => "9.9.9")))
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, /gem_version 9.9.9 != #{Regexp.escape(Eikogram::Emf::VERSION)}/o])
  end

  it "rejects provenance recording another revision than the expected one" do
    other = "b" * 40
    _out, err, status = script.call("check_native_package", "--directory", @good, "--revision", other)
    expect([status.exitstatus, err]).to match([1, /revision #{@revision} != #{other}/])
  end

  it "rejects a gem missing a file the source gemspec lists" do
    dir = rebuild.call(ruby_gem) do |extracted, spec|
      FileUtils.rm(File.join(extracted, "exe/eikogram-emf"))
      spec.files -= ["exe/eikogram-emf"]
      spec.executables = []
    end
    _out, err, status = check.call(dir)
    expect([status.exitstatus, err]).to match([1, %r{missing exe/eikogram-emf}])
  end
end

RSpec.describe "native install smoke integrity without a toolchain" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:platform) { Gem::Platform.local.to_s }
  let(:payload) { "not a native library" }
  let(:manifest) do
    { "library" => "broken.so", "abi_version" => 1, "sha256" => Digest::SHA256.hexdigest(payload) }
  end
  let(:package) do
    lambda do |directory, native: true, include_library: true|
      stage = File.join(directory, "stage")
      FileUtils.mkdir_p(stage)
      spec = Dir.chdir(root) { Gem::Specification.load("eikogram-emf.gemspec").dup }
      spec.files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(stage, file)))
        FileUtils.cp(File.join(root, file), File.join(stage, file))
      end
      if native
        spec.platform = platform
        relative = "lib/eikogram/emf/native/platforms.json"
        FileUtils.mkdir_p(File.join(stage, "lib/eikogram/emf/native", platform))
        File.write(File.join(stage, relative), JSON.generate(manifest))
        spec.files += [relative]
        if include_library
          relative = "lib/eikogram/emf/native/#{platform}/broken.so"
          File.binwrite(File.join(stage, relative), payload)
          spec.files += [relative]
        end
      end
      Dir.chdir(stage) do
        name = Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(spec, true) }
        FileUtils.mv(name, directory)
      end
    end
  end
  let(:smoke) do
    lambda do |directory, selected = platform|
      Open3.capture3({ "PATH" => "" }, RbConfig.ruby, File.join(root, "script/native_install_smoke"),
                     "--directory", directory, "--platform", selected, "--require-native", "--forbid-compiler")
    end
  end

  it "rejects an installed library whose checksum differs from its manifest before loading it" do
    manifest["sha256"] = "0" * 64
    Dir.mktmpdir("emf-install-integrity") do |directory|
      package.call(directory)
      out, err, status = smoke.call(directory)
      expect([status.exitstatus, err]).to match([1, /native install smoke failed: installed library sha256 mismatch/])
      expect(out).to include("compilers on PATH: none")
    end
  end

  it "still reports a library load failure when the checksum matches corrupt bytes" do
    Dir.mktmpdir("emf-install-integrity") do |directory|
      package.call(directory)
      _out, err, status = smoke.call(directory)
      expect([status.exitstatus, err]).to match([1, /native install smoke failed: .*does not export "emf_abi_version"/])
    end
  end

  it "reports a missing installed library before attempting its checksum" do
    Dir.mktmpdir("emf-install-integrity") do |directory|
      package.call(directory, include_library: false)
      _out, err, status = smoke.call(directory)
      expect([status.exitstatus, err]).to match([1, /native install smoke failed: installed library missing:/])
    end
  end

  it "rejects a source installation without its runtime dependency" do
    Dir.mktmpdir("emf-install-source") do |directory|
      package.call(directory, native: false)
      out, err, status = smoke.call(directory, "ruby")
      expect(status.exitstatus).to eq(1)
      expect(err).to include("source runtime auto failed", "bindata")
      expect(out).to include("compilers on PATH: none")
    end
  end
end
