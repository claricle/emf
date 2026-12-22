# frozen_string_literal: true

# The Rust extension targets the CRuby C API through rb_sys/magnus. On engines
# that cannot build it (JRuby has no C-extension support, TruffleRuby cannot load
# magnus-produced cdylibs), when the pure-Ruby parser is requested explicitly, or
# when no Rust toolchain is present, emit a no-op Makefile so the source gem
# installs cleanly: lib/eikogram/emf/backend.rb then answers with the Ruby parser, or with
# the Fiddle lane when a platform library is installed. The toolchain check
# matters for platforms the cross-gem matrix does not precompile; without it,
# `gem install` fails on machines that never asked for a compiler.
def write_noop_makefile!(reason)
  File.write("Makefile", <<~MAKEFILE)
    all:
    install:
    clean:
  MAKEFILE
  warn "emf: skipping the Rust extension (#{reason}) " \
       "(the Ruby parser, or the Fiddle native lane, will be used)"
  exit 0
end

write_noop_makefile!("EMF_PURE_RUBY=1") if ENV["EMF_PURE_RUBY"] == "1"
write_noop_makefile!("EMF_NATIVE=0") if ENV["EMF_NATIVE"] == "0"
write_noop_makefile!(RUBY_ENGINE) if RUBY_ENGINE != "ruby"

require "mkmf"

write_noop_makefile!("no cargo on PATH") unless ENV["EMF_NATIVE"] == "1" || find_executable("cargo")

require "rb_sys/mkmf"

create_rust_makefile("eikogram/emf/emf_native") do |rust|
  rust.profile = ENV.fetch("RB_SYS_CARGO_PROFILE", :dev).to_sym

  # cargo rustc builds dependency cdylibs verbatim; every dylib in the build
  # resolves ruby symbols from the host process at load time, so every link must
  # tolerate undefined symbols. extconf runs as a subprocess, so the flag has to
  # be baked into the Makefile.
  rust.extra_rustflags = %w[-C link-arg=-Wl,-undefined,dynamic_lookup] if RbConfig::CONFIG["host_os"].include?("darwin")

  rust.use_stable_api_compiled_fallback = true
  rust.force_install_rust_toolchain = false
end
