# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

require "spec_helper"

RSpec.describe "script/publish_release_gems" do
  def root = File.expand_path("../..", __dir__)

  # Fake `gem`: behaviour per file comes from <name>.push / <name>.remote files
  # under $FAKE_GEM_STATE. push logs the call; "exists" mimics rubygems.org,
  # "error" is any other failure. fetch copies <name>.remote into the cwd.
  def fake_gem = <<~'RUBY'
    #!/usr/bin/env ruby
    state = ENV.fetch("FAKE_GEM_STATE")
    command, *args = ARGV
    case command
    when "push"
      name = File.basename(args.first)
      File.open(File.join(state, "calls.log"), "a") { |f| f.puts "push #{name}" }
      mode = File.read(File.join(state, "#{name}.push")).strip
      case mode
      when "ok" then puts "Successfully registered gem: #{name}"
      when "exists" then puts "Pushing gem to https://rubygems.org...\nRepushing of gem versions is not allowed.\nPlease use `gem yank` to remove bad gem releases."; exit 1
      else warn "ERROR:  While executing gem ... (Gem::RubyGemsVersionCheck) #{mode}"; exit 1
      end
    when "fetch"
      File.open(File.join(state, "calls.log"), "a") { |f| f.puts args.join(" ") }
      platform = args.include?("--platform") ? "-#{args[args.index('--platform') + 1]}" : ""
      name = "eikogram-emf-#{args[args.index('--version') + 1]}#{platform}.gem"
      remote = File.join(state, "#{name}.remote")
      abort "ERROR:  Could not find a valid gem 'eikogram-emf'" unless File.exist?(remote)
      File.write(name, File.read(remote))
      puts "Downloaded #{name.delete_suffix('.gem')}"
    end
  RUBY

  before do
    @tmp = Dir.mktmpdir("emf-publish-spec")
    @state = File.join(@tmp, "state")
    @gems = File.join(@tmp, "gems")
    @tools = File.join(@tmp, "bin")
    [@state, @gems, @tools].each { |dir| FileUtils.mkdir_p(dir) }
    File.write(File.join(@tools, "gem"), fake_gem)
    File.chmod(0o755, File.join(@tools, "gem"))
  end

  after { FileUtils.rm_rf(@tmp) }

  def add_gem(name, push:, remote: nil)
    File.write(File.join(@gems, name), "local bytes of #{name}")
    paths = Dir.glob(File.join(@gems, "*.gem"))
    sums = paths.map { |path| "#{Digest::SHA256.file(path).hexdigest}  #{File.basename(path)}\n" }.join
    File.write(File.join(@gems, "SHA256SUMS"), sums)
    File.write(File.join(@state, "#{name}.push"), push)
    File.write(File.join(@state, "#{name}.remote"), remote) if remote
  end

  def publish
    env = { "PATH" => "#{@tools}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", "FAKE_GEM_STATE" => @state }
    out, err, status = Open3.capture3(env, RbConfig.ruby, File.join(root, "script/publish_release_gems"), "--directory", @gems)
    [status.exitstatus, out, err]
  end

  def calls = File.exist?(File.join(@state, "calls.log")) ? File.readlines(File.join(@state, "calls.log"), chomp: true) : []

  it "pushes every gem when all versions are new" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "ok")
    status, out, = publish
    expect(status).to eq(0)
    expect(out).to include("pushed eikogram-emf-1.0.0.gem", "pushed eikogram-emf-1.0.0-arm64-darwin.gem", "published 2 gems")
    expect(calls).to eq(["push eikogram-emf-1.0.0-arm64-darwin.gem", "push eikogram-emf-1.0.0.gem"])
  end

  it "continues and reports a gem already published with identical bytes" do
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "exists", remote: "local bytes of eikogram-emf-1.0.0-arm64-darwin.gem")
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    status, out, = publish
    expect(status).to eq(0)
    expect(out).to include("already published, identical: eikogram-emf-1.0.0-arm64-darwin.gem", "pushed eikogram-emf-1.0.0.gem")
    expect(calls).to include("eikogram-emf --version 1.0.0 --prerelease --platform arm64-darwin")
  end

  it "fetches the source gem without a platform" do
    add_gem("eikogram-emf-1.0.0.gem", push: "exists", remote: "local bytes of eikogram-emf-1.0.0.gem")
    status, = publish
    expect(status).to eq(0)
    expect(calls).to include("eikogram-emf --version 1.0.0 --prerelease")
  end

  it "fails when the published gem has different bytes" do
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "exists", remote: "someone else's bytes")
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    status, _out, err = publish
    expect(status).to eq(1)
    expect(err).to match(/eikogram-emf-1\.0\.0-arm64-darwin\.gem is already published with different bytes/)
    expect(calls).not_to include("push eikogram-emf-1.0.0.gem")
  end

  it "fails when the published gem cannot be fetched back" do
    add_gem("eikogram-emf-1.0.0.gem", push: "exists")
    status, _out, err = publish
    expect(status).to eq(1)
    expect(err).to match(/already published but could not be fetched back/)
  end

  it "fails on any other push error" do
    add_gem("eikogram-emf-1.0.0.gem", push: "network down")
    status, _out, err = publish
    expect(status).to eq(1)
    expect(err).to match(/gem push eikogram-emf-1\.0\.0\.gem failed:.*network down/m)
    expect(calls).to eq(["push eikogram-emf-1.0.0.gem"])
  end

  it "stops at the first failure and reports what was already published" do
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "ok")
    add_gem("eikogram-emf-1.0.0-x86_64-linux-gnu.gem", push: "boom")
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    status, out, err = publish
    expect(status).to eq(1)
    expect(out).to include("pushed eikogram-emf-1.0.0-arm64-darwin.gem")
    expect(err).to include("published or already identical before the failure: eikogram-emf-1.0.0-arm64-darwin.gem")
    expect(calls).to eq(["push eikogram-emf-1.0.0-arm64-darwin.gem", "push eikogram-emf-1.0.0-x86_64-linux-gnu.gem"])
  end

  it "fails on an empty directory" do
    status, _out, err = publish
    expect(status).to eq(1)
    expect(err).to include("no gems found")
  end

  it "rejects modified bytes in any gem before attempting the first push" do
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "ok")
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    File.write(File.join(@gems, "eikogram-emf-1.0.0.gem"), "tampered after verification")
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /sha256 mismatch.*eikogram-emf-1.0.0.gem/, []])
  end

  it "requires the verified checksum manifest before pushing" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    FileUtils.rm(File.join(@gems, "SHA256SUMS"))
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /missing SHA256SUMS/, []])
  end

  it "rejects an extra gem absent from the verified manifest" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    File.write(File.join(@gems, "eikogram-emf-2.0.0.gem"), "unverified")
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /checksum inventory.*eikogram-emf-2.0.0.gem/, []])
  end

  it "rejects a missing gem from the verified manifest" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    add_gem("eikogram-emf-1.0.0-arm64-darwin.gem", push: "ok")
    FileUtils.rm(File.join(@gems, "eikogram-emf-1.0.0-arm64-darwin.gem"))
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /checksum inventory.*eikogram-emf-1.0.0-arm64-darwin.gem/, []])
  end

  it "rejects duplicate checksum entries before pushing" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    manifest = File.join(@gems, "SHA256SUMS")
    File.write(manifest, File.read(manifest) * 2)
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /duplicate checksum.*eikogram-emf-1.0.0.gem/, []])
  end

  it "rejects checksum paths outside the flat verified directory" do
    add_gem("eikogram-emf-1.0.0.gem", push: "ok")
    manifest = File.join(@gems, "SHA256SUMS")
    File.write(manifest, File.read(manifest).sub("  eikogram-emf-", "  ../eikogram-emf-"))
    status, _out, err = publish
    expect([status, err, calls]).to match([1, /invalid SHA256SUMS entry/, []])
  end

  it "preserves manual release and the environment-free trusted publisher identity" do
    workflow = YAML.safe_load_file(File.join(root, ".github/workflows/release.yml"))
    triggers = workflow["on"] || workflow[true]
    expect(triggers.keys).to eq(["workflow_dispatch"])
    expect(triggers.dig("workflow_dispatch", "inputs", "dry_run", "default")).to be(true)
    publish_job = workflow.dig("jobs", "publish")
    expect(publish_job["if"]).to eq("${{ !inputs.dry_run }}")
    expect(publish_job["permissions"]).to eq("contents" => "read", "id-token" => "write")
    expect(publish_job).not_to have_key("environment")
    credentials = publish_job["steps"].filter_map { |step| step["uses"] }.grep(%r{rubygems/configure-rubygems-credentials@})
    expect(credentials).to eq(["rubygems/configure-rubygems-credentials@dc5a8d8553e6ee01fc26761a49e99e733d17954a"])
  end

  it "is the only thing the workflow's publish job pushes with, and no step overrides a GITHUB_ variable" do
    text = File.read(File.join(root, ".github/workflows/release.yml"))
    steps = YAML.safe_load(text).dig("jobs", "publish", "steps")
    expect(steps.filter_map { |step| step["run"] }.join).to include("script/publish_release_gems --directory verified")
    expect(steps.filter_map { |step| step["run"] }.join).not_to match(/gem push/)
    expect(text).not_to match(/^\s+(-e )?GITHUB_\w+[:=]/)
  end
end
