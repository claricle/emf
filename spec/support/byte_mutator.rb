# frozen_string_literal: true

module Eikogram
  module Emf
    module SpecSupport
      # Mutates a pristine fixture each time; a seed and operation reproduce the bytes.
      class ByteMutator
        OPERATIONS = %i[bit_flip truncate corrupt_field splice].freeze
        BOUNDARIES = [0, 1, 3, 7, 0x7FFFFFFF, 0xFFFFFFFF].freeze

        def initialize(bytes, format:)
          @bytes = bytes.b
          @format = format
          @records = record_ranges
        end

        def mutate(seed:, operation:)
          random = Random.new(seed)
          bytes = @bytes.dup
          case operation
          when :bit_flip
            offset = random.rand(bytes.bytesize)
            bytes.setbyte(offset, bytes.getbyte(offset) ^ (1 << random.rand(8)))
          when :truncate
            bytes = bytes.byteslice(0, random.rand(bytes.bytesize))
          when :corrupt_field
            offset = field_offsets.sample(random: random)
            bytes[offset, 4] = BOUNDARIES.sample(random: random).then { |value| [value].pack("V") }
          when :splice
            source = @records.sample(random: random)
            target = @records.sample(random: random)
            bytes.insert(target.begin, @bytes.byteslice(source))
          else
            raise ArgumentError, "unknown mutation: #{operation}"
          end
          bytes
        end

        private

        def wmf_header_offset
          @bytes.start_with?([0x9AC6CDD7].pack("V")) ? 22 : 0
        end

        def record_ranges
          offset = @format == :wmf ? wmf_header_offset + 18 : 0
          minimum = @format == :wmf ? 6 : 8
          ranges = []
          while offset + minimum <= @bytes.bytesize
            size_offset = @format == :wmf ? offset : offset + 4
            size = @bytes.unpack1("V", offset: size_offset)
            size *= 2 if @format == :wmf
            break if size < minimum || offset + size > @bytes.bytesize

            ranges << (offset...(offset + size))
            offset += size
          end
          ranges
        end

        def field_offsets
          # File length/counts and record lengths; aligned body words also reach
          # counts and the nested EMF+ Size/DataSize fields inside EMR_COMMENT.
          header = @format == :wmf ? [wmf_header_offset + 6, wmf_header_offset + 12] : [48, 52]
          header + @records.flat_map do |range|
            start = @format == :wmf ? range.begin : range.begin + 4
            (start..(range.end - 4)).step(4).to_a
          end
        end
      end
    end
  end
end
