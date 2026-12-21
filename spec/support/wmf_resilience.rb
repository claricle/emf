# frozen_string_literal: true

require "digest"
require "json"
require "rbconfig"
require_relative "process_supervisor"

# Runs each committed WMF resilience seed in a supervised child with the backend forced. A seed passes only when its
# child exits 0 within the wall and RSS limits, reports the expected outcome (parsed, recovered or rejected), keeps the
# source bytes through serialize/reparse/serialize for parsed input, repairs a recovered input to a clean fixed point,
# and survives a deterministic battery of truncations and
# byte mutations whose every result is a parsed document or an Eikogram::Emf::Error.
module WmfResilience
  SEED_DIR = "emf-rs/fuzz/seeds/wmf-resilience"
  BACKENDS = %w[native ruby].freeze
  KEPT = %w[parsed recovered].freeze
  FLIPS = [0x00, 0xFF, 0x80, 0x01].freeze

  module_function

  def seed_paths(root)
    Dir.glob(File.join(root, SEED_DIR, "*.wmf")).map { |path| path.delete_prefix("#{root}/") }
  end

  # Parsed means a document that serializes back to the input; recovered means a document that carries parse errors
  # and serializes to a repaired file whose reparse gains no error, with the same records; rejected means an Eikogram::Emf::Error.
  # Nothing else is defined.
  def classify(bytes)
    require "eikogram/emf"
    document = Eikogram::Emf.parse(bytes)
    return classify_recovered(document) unless document.errors.empty?

    again = Eikogram::Emf.serialize(Eikogram::Emf.parse(Eikogram::Emf.serialize(document)))
    { "outcome" => "parsed", "round_trip" => Eikogram::Emf.serialize(document) == bytes && again == bytes ? "ok" : "bytes_changed" }
  rescue Eikogram::Emf::Native::Unavailable => e
    # An Eikogram::Emf::Error subclass, but a missing library is a setup failure, never a verdict on the bytes.
    { "outcome" => "undefined", "exception" => e.class.name }
  rescue Eikogram::Emf::Error => e
    { "outcome" => "rejected", "exception" => e.class.name }
  rescue StandardError, NotImplementedError => e
    { "outcome" => "undefined", "exception" => e.class.name, "message" => e.message.byteslice(0, 256) }
  end

  def classify_recovered(document)
    repaired = Eikogram::Emf.serialize(document)
    reparsed = Eikogram::Emf.parse(repaired)
    same_records = record_state(reparsed) == record_state(document)
    # Drift and the checksum are repaired; a record kept verbatim (a negative text length) keeps its error on reparse.
    # A reparse may keep an error the input had, never gain one.
    kept = reparsed.errors.map { |error| error.evidence.check } - document.errors.map { |error| error.evidence.check }
    fixed = kept.empty? && Eikogram::Emf.serialize(reparsed) == repaired && same_records
    { "outcome" => "recovered", "round_trip" => fixed ? "ok" : "bytes_changed" }
  end

  # Records have no value equality, so compare class and instance state.
  def record_state(document)
    document.records.map do |record|
      [record.class, record.instance_variables.to_h { |name| [name, record.instance_variable_get(name)] }]
    end
  end

  def observe(path)
    bytes = File.binread(path)
    base = classify(bytes)
    mutations = mutate(bytes).map { |label, mutated| [label, classify(mutated)] }
    bad = mutations.reject { |_label, result| defined_result?(result) }
    base.merge("mutations" => mutations.size, "undefined" => bad.first(5).map { |label, result| { "mutation" => label }.merge(result) })
  end

  def defined_result?(result)
    result["outcome"] == "rejected" || (KEPT.include?(result["outcome"]) && result["round_trip"] == "ok")
  end

  def mutate(bytes)
    truncations = (0...bytes.bytesize).map { |length| ["truncate-#{length}", bytes.byteslice(0, length)] }
    flips = (0...bytes.bytesize).flat_map do |offset|
      FLIPS.map { |value| ["set-#{offset}-#{value}", with_byte(bytes, offset, value)] }
    end
    truncations + flips + [["trailing-garbage", bytes + ("\xFF".b * 64)]]
  end

  def with_byte(bytes, offset, value)
    copy = bytes.b
    copy.setbyte(offset, value)
    copy
  end

  class Runner
    def initialize(root:, backend:, wall_seconds:, rss_limit_bytes:)
      raise ArgumentError, "backend must be one of #{BACKENDS.join(', ')}" unless BACKENDS.include?(backend)

      @root = root
      @backend = backend
      @supervisor = ProcessSupervisor.new(wall_seconds: wall_seconds, rss_limit_bytes: rss_limit_bytes)
    end

    def call(paths)
      paths.map { |path| verdict(path) }
    end

    private

    def verdict(path)
      file = File.join(@root, path)
      before = Digest::SHA256.file(file).hexdigest
      result = @supervisor.call([RbConfig.ruby, "-I", File.join(@root, "lib"), __FILE__, "--observe", file],
                                env: { "EMF_BACKEND" => @backend })
      { "path" => path, "status" => result.status.to_s, "exit_code" => result.exit_code, "signal" => result.signal,
        "elapsed_seconds" => result.elapsed.round(3), "peak_rss_bytes" => result.peak_rss_bytes,
        "unchanged" => before == Digest::SHA256.file(file).hexdigest, "observation" => observation(result) }
    end

    def observation(result)
      return {} unless result.success?

      parsed = JSON.parse(result.output.lines.map(&:strip).reject(&:empty?).last.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end
  end
end

if $PROGRAM_NAME == __FILE__ && ARGV.shift == "--observe"
  output = $stdout.dup
  $stdout.reopen(File::NULL, "w")
  $stderr.reopen(File::NULL, "w")
  output.write(JSON.generate(WmfResilience.observe(ARGV.fetch(0))))
  output.close
end
