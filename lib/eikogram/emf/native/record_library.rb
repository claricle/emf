# frozen_string_literal: true

require "fiddle"

module Eikogram
  module Emf
    module Native
      # The record ABI of the emf-rs workspace's eikogram-emf-ffi crate, bound function by
      # function. A document is an opaque handle: `emf_parse` makes one, the
      # accessors question it by record index, `emf_serialize` writes it back and
      # `emf_document_free` releases it.
      #
      # The ABI carries framing, not values: a record is a type, a size and its
      # parameter bytes. Nothing here reads a metafile's fields.
      class RecordLibrary
        # `emf_parse` returned no document: the framer refused the input, for the
        # reason the library gives.
        class Refused < FormatError; end

        POINTER = Fiddle::TYPE_VOIDP
        SIZE_T = Fiddle::TYPE_SIZE_T
        # The ABI's uint32 results are unsigned: a record type uses all 32 bits.
        UINT32 = -Fiddle::TYPE_INT
        SIGNATURES = {
          emf_parse: [[POINTER, SIZE_T], POINTER],
          emf_rs_version: [[], POINTER],
          emf_document_kind: [[POINTER], UINT32],
          emf_record_count: [[POINTER], SIZE_T],
          emf_record_type: [[POINTER, SIZE_T], UINT32],
          emf_record_size: [[POINTER, SIZE_T], UINT32],
          emf_record_payload: [[POINTER, SIZE_T, POINTER, SIZE_T], SIZE_T],
          emf_serialize: [[POINTER, POINTER, SIZE_T], SIZE_T],
          emf_document_free: [[POINTER], Fiddle::TYPE_VOID],
          emf_last_error_message: [[], POINTER]
        }.freeze
        KINDS = { 1 => :wmf, 2 => :emf, 3 => :emf_plus }.freeze
        # No message of this library comes close; the bound keeps a damaged
        # terminator from walking memory.
        MAX_MESSAGE_BYTES = 4096

        def initialize(path)
          raise Unavailable, "native backend requires a 64-bit process" unless Fiddle::SIZEOF_VOIDP == 8

          @library = Fiddle.dlopen(path)
          @functions = SIGNATURES.to_h do |name, (arguments, result)|
            [name, Fiddle::Function.new(@library[name.to_s], arguments, result)]
          end
        rescue Fiddle::DLError => e
          raise Unavailable, "native backend could not load: #{e.message}"
        end

        # The version of the eikogram-emf crate the library wraps.
        def version
          read_string(invoke(:emf_rs_version))
        end

        # Parses `bytes` and yields the document handle. The handle is released
        # when the block returns or raises. Raises Refused, carrying the library's
        # message, when the framer rejects the input.
        def document(bytes)
          handle = invoke(:emf_parse, bytes, bytes.bytesize)
          raise Refused, last_error if null?(handle)

          yield handle
        ensure
          invoke(:emf_document_free, handle) if handle && !null?(handle)
        end

        # The format the document was parsed as, or nil for a handle that is not
        # a document.
        def kind(handle)
          KINDS[invoke(:emf_document_kind, handle)]
        end

        # One [type, size] pair per record after the header, in record order and
        # ending with the closing record.
        #
        # A handle from `document` is live and every index asked for here is in
        # range, which are the only conditions under which an accessor fails, so
        # the walk does not ask for an error it cannot have.
        def frames(handle)
          Array.new(invoke(:emf_record_count, handle)) do |index|
            [invoke(:emf_record_type, handle, index), invoke(:emf_record_size, handle, index)]
          end
        end

        # The parameter bytes of one record: what follows its framing fields.
        def record_payload(handle, index)
          buffer(:emf_record_payload, handle, index)
        end

        # The whole metafile as the library writes it back, which is the input it
        # was parsed from.
        def serialize(handle)
          buffer(:emf_serialize, handle)
        end

        private

        def invoke(name, *arguments)
          @functions.fetch(name).call(*arguments)
        end

        # The ABI's buffer protocol: one call learns the length, a second fills
        # the caller's buffer of exactly that size.
        def buffer(name, *arguments)
          needed = invoke(name, *arguments, nil, 0)
          return "".b if needed.zero?

          out = "\0".b * needed
          written = invoke(name, *arguments, out, needed)
          raise Error, "#{name}: wrote #{written} of #{needed} bytes" unless written == needed

          out
        end

        def null?(pointer)
          pointer.nil? || pointer.null?
        end

        # The bytes up to the terminator of the C string at `pointer`, read one
        # at a time so that nothing past the terminator is touched.
        def read_string(pointer)
          return "".b if null?(pointer)

          string = +"".b
          index = 0
          while index < MAX_MESSAGE_BYTES && (byte = pointer[index, 1]) && byte != "\0"
            string << byte
            index += 1
          end
          string.force_encoding(Encoding::UTF_8)
        end

        # Why the last call on this thread failed. Read only where a call has just
        # failed: emf-rs 0.1.0 owns the stored message until its next call, and
        # hands out a pointer it does not keep when no error is pending.
        def last_error
          read_string(invoke(:emf_last_error_message))
        end
      end
    end
  end
end
