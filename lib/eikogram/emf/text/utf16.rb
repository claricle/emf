# frozen_string_literal: true

module Eikogram
  module Emf
    module Text
      # UTF-16LE decoding with the same replacement semantics as String#encode.
      module Utf16
        Result = Struct.new(:string, :diagnostics, keyword_init: true)
        # Offsets are zero-based bytes within the supplied text, not the record.
        Problem = Struct.new(:code, :byte_offset, keyword_init: true)

        module_function

        def decode(bytes)
          string = bytes.dup.force_encoding(Encoding::UTF_16LE)
                        .encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          Result.new(string: string, diagnostics: problems(bytes))
        end

        def problems(bytes)
          units = bytes.unpack("v*")
          diagnostics = []
          units.each_with_index do |unit, index|
            code = problem_code(units, unit, index)
            diagnostics << Problem.new(code: code, byte_offset: index * 2) if code
          end
          diagnostics << Problem.new(code: :odd_length, byte_offset: bytes.bytesize - 1) if bytes.bytesize.odd?
          diagnostics
        end
        private_class_method :problems

        def problem_code(units, unit, index)
          return :embedded_nul if unit.zero?

          if unit.between?(0xD800, 0xDBFF)
            :unpaired_surrogate unless units[index + 1]&.between?(0xDC00, 0xDFFF)
          elsif unit.between?(0xDC00, 0xDFFF)
            :unpaired_surrogate unless index.positive? && units[index - 1].between?(0xD800, 0xDBFF)
          end
        end
        private_class_method :problem_code
      end
    end
  end
end
