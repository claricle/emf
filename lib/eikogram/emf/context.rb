# frozen_string_literal: true

require "monitor"

module Eikogram
  module Emf
    # CONTEXT: the per-Ractor state of the EMF runtime — the registries that
    # grow while the gem runs, the objects that are built lazily, and the locks
    # that guard them. A context is never shared across Ractors, so nothing in
    # it has to be shareable: each Ractor builds its own.
    #
    # The main Ractor may reach its context from several threads, so every value
    # is created under the context's own guard.
    #
    # Global read-only content does not live here. It is built once and shared
    # with every Ractor through Eikogram::Emf.read_only.
    class Context
      def initialize
        @guard = Mutex.new
        @memos = {}
        @caches = {}
        @identity_caches = {}
        @locks = {}
      end

      # The value `name` of this Ractor: the block runs once per Ractor, under the
      # lock registered under the same name. That lock is a Monitor, so a build
      # that reaches its own memo again does not deadlock.
      def memo(name)
        return @memos[name] if @memos.key?(name)

        lock(name).synchronize do
          @memos[name] = yield unless @memos.key?(name)
          @memos[name]
        end
      end

      # Sets the value `name` of this Ractor, replacing a memoized one.
      def set(name, value)
        @guard.synchronize { @memos[name] = value }
      end

      # Forgets the memoized value `name` of this Ractor, so the next `memo`
      # call builds it again.
      def forget(name)
        @guard.synchronize { @memos.delete(name) }
      end

      # A cache of this Ractor keyed by value, for a registry that grows at
      # runtime (one entry per name).
      def cache(name)
        @caches[name] || @guard.synchronize { @caches[name] ||= {} }
      end

      # A cache of this Ractor keyed by identity, for a registry that holds one
      # entry per object.
      def identity_cache(name)
        @identity_caches[name] || @guard.synchronize { @identity_caches[name] ||= {}.compare_by_identity }
      end

      # The reentrant lock of this Ractor registered under `name`.
      def lock(name)
        @locks[name] || @guard.synchronize { @locks[name] ||= Monitor.new }
      end
    end
  end
end
