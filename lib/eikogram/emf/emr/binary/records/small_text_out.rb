# frozen_string_literal: true

require "bindata"
require "eikogram/emf/text/utf16"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/body_argument"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMRSMALLTEXTOUT (MS-EMF 2.3.5.37).
          # Layout: emr, Dest, cChars, fuOptions, iGraphicsMode, exScale (float),
          # eyScale (float), Bounds (RECTL, absent under ETO_NO_RECT), TextString
          # (cChars characters: 8-bit under ETO_SMALL_CHARS, else UTF-16LE).
          # Bounds and text are absent when the record is too short for them, and
          # the bytes they would cover stay in `trailing`, so the record keeps
          # its class and writes back its exact bytes. `body` is every byte after
          # the 36-byte fixed part.
          class SmallTextOut < Eikogram::Emf::Emr::Binary::Record
            FIXED_SIZE = 36
            ETO_NO_RECT = 0x100
            ETO_SMALL_CHARS = 0x200
            extend BodyArgument

            # Readers return detached binary Strings and raise ArgumentError for
            # a truncated field; writers check the value before changing bytes.
            # Bounds and text are read and written at the current c_chars and
            # fu_options, where a re-parse of the written record finds them.
            module Access
              def bounds
                return if no_rectangle?

                bounds_body.byteslice(0, 16)
              end

              def bounds=(value)
                raise ArgumentError, "small text output has no bounds rectangle" if no_rectangle?

                bytes = bounds_body
                bytes[0, 16] = checked_span(value, 16).b
                self.body = bytes
              end

              def text_bytes
                text_body.byteslice(text_start - FIXED_SIZE, text_length)
              end

              def text_bytes=(value)
                bytes = text_body
                bytes[text_start - FIXED_SIZE, text_length] = checked_span(value, text_length).b
                self.body = bytes
              end
            end

            int32 :x_dest
            int32 :y_dest
            uint32 :c_chars
            uint32 :fu_options
            uint32 :i_graphics_mode
            float32_le :ex_scale
            float32_le :ey_scale
            string :bounds, length: 16, onlyif: :bounds_present?
            string :text_bytes, read_length: :text_length, onlyif: :text_present?
            rest :trailing
            # After the fields: BinData refuses a field that shadows a method.
            prepend Access

            # The text as UTF-8: Windows-1252 under ETO_SMALL_CHARS, else UTF-16LE.
            def text
              bytes = text_bytes
              return Eikogram::Emf::Text::Utf16.decode(bytes).string unless small_chars?

              bytes.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
            end

            # UTF-16 problems in the text (none for 8-bit text); byte offsets are
            # within the text.
            def text_diagnostics
              bytes = text_bytes
              small_chars? ? [] : Eikogram::Emf::Text::Utf16.decode(bytes).diagnostics
            end

            def body
              to_binary_s.byteslice(FIXED_SIZE..) || "".b
            end

            def body=(value)
              read(to_binary_s.byteslice(0, FIXED_SIZE) + value.to_s.b)
            end

            def assign(val)
              return super unless val.respond_to?(:key?) && (val.key?(:body) || val.key?("body"))

              bytes = val.key?(:body) ? val[:body] : val["body"]
              super(val.reject { |key, _| key.to_s == "body" })
              self.body = bytes
            end

            private

            # Whether Bounds and TextString are present is settled while the
            # record is read and fixed afterwards, so a later fu_options or
            # c_chars edit never drops or adds bytes the record was read with.
            def do_read(io)
              @available = io.num_bytes_remaining
              @settled = {}
              @settling = true
              super
            ensure
              @settling = false
            end

            def settled(name)
              return @settled[name] if @settled&.key?(name)

              value = yield
              @settled[name] = value if @settling
              value
            end

            def no_rectangle?
              fu_options.to_i.anybits?(ETO_NO_RECT)
            end

            def small_chars?
              fu_options.to_i.anybits?(ETO_SMALL_CHARS)
            end

            def text_start
              FIXED_SIZE + (no_rectangle? ? 0 : 16)
            end

            def text_length
              c_chars.to_i * (small_chars? ? 1 : 2)
            end

            # A record built from field values has every field its options name.
            def bounds_present?
              settled(:bounds) { !no_rectangle? && (@available.nil? || text_start <= @available) }
            end

            def text_present?
              settled(:text) { @available.nil? || text_start + text_length <= @available }
            end

            def bounds_body
              bytes = body.b
              raise ArgumentError, "truncated small text output bounds" if bytes.bytesize < 16

              bytes
            end

            def text_body
              bytes = body.b
              raise ArgumentError, "truncated small text output body" if bytes.bytesize < text_start - FIXED_SIZE + text_length

              bytes
            end

            def checked_span(value, length)
              return value if value.is_a?(String) && value.bytesize == length

              raise ArgumentError, "small text output value must be a String of #{length} bytes"
            end
          end
        end
      end
    end
  end
end
