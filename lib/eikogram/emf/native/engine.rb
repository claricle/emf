# frozen_string_literal: true

module Eikogram
  module Emf
    module Native
      # The magnus tier: the gem's own framing core (emf-rs/crates/eikogram-emf-ffi), compiled
      # into the gem as ext/emf_native and loaded as Eikogram::Emf::NativeEngine. Probed once;
      # when the extension is absent (a source install without cargo), switched off,
      # or unloadable, parsing stays on the Fiddle lane or on the Ruby parser.
      #
      # EMF_PURE_RUBY=1 forces the Ruby parser for the whole gem (see
      # Eikogram::Emf::Backend); EMF_NATIVE=0 skips the extension at install and at runtime
      # and leaves the Fiddle lane in place.
      module Engine
        class << self
          def available?
            return false if disabled?

            # GLOBAL READ-ONLY: the probe answers for the whole process, so its
            # result is built once, frozen and shared with every Ractor.
            Eikogram::Emf.read_only(self, :AVAILABLE) { probe }
          end

          # The extension module, which owns the whole engine surface.
          def resolve
            raise Unavailable, "the magnus native engine is not compiled" unless available?

            ::Eikogram::Emf::NativeEngine
          end

          private

          # Read on every call, not memoized: the gates must answer for the process
          # as it is now, so a caller that switches the engine off mid-run (a spec
          # forcing one lane, a tool forcing the Ruby parser) is obeyed.
          def disabled?
            ENV["EMF_PURE_RUBY"] == "1" || ENV["EMF_NATIVE"] == "0"
          end

          def probe
            load_extension
            abi_compatible?
          rescue StandardError, ScriptError
            false
          end

          # A compiled extension is staged per Ruby ABI (lib/eikogram/emf/3.1/emf_native);
          # an in-tree `rake compile` puts it beside the Ruby sources instead.
          def load_extension
            require "eikogram/emf/#{RUBY_VERSION.split('.')[0, 2].join('.')}/emf_native"
          rescue LoadError
            require "eikogram/emf/emf_native"
          end

          # The extension names the ABI it was built against; the hydrators read one
          # schema, so a mismatched engine must answer "absent", not half-work.
          def abi_compatible?
            return false unless ::Eikogram::Emf.const_defined?(:NativeEngine, false)

            engine = ::Eikogram::Emf::NativeEngine
            engine.respond_to?(:abi_version) && engine.abi_version == 1
          end
        end
      end
    end
  end
end
