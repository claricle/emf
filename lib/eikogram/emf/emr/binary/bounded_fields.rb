# frozen_string_literal: true

require "eikogram/emf/emr/binary/body_argument"

module Eikogram
  module Emf
    module Emr
      module Binary
        # Typed fields for a record whose body may be shorter than its layout or
        # whose byte counts may overrun it (the MS-EMF 2.3.7 / 2.3.8 colour
        # records). Each field names the record offset (header included) it ends
        # at. A parsed field is present only when every field before it is and
        # it ends inside the record, so any body reads without error, the record
        # keeps its class, and the bytes no field could type stay verbatim in the
        # `rest :trailing` field. A record built from field values has every field.
        #
        #   bounded :uint32, :cb_name, ends: 20, read_only: true
        #   bounded :string, :name_bytes, ends: -> { 20 + cb_name }, read_length: :cb_name
        #   rest :trailing
        #
        # Readers return plain values (Integer, binary String, Array) and raise
        # ArgumentError for an absent field. Writers raise ArgumentError for an
        # absent field, a value of the wrong type or a span of another length,
        # and RangeError for an integer outside its field, before changing
        # anything. `body` is the bytes after the 8-byte header; assigning it (or
        # passing `body:` to new) re-reads the fields from those bytes.
        module BoundedFields
          RANGES = {
            uint32: 0..0xFFFF_FFFF, int32: -0x8000_0000..0x7FFF_FFFF, int32le: -0x8000_0000..0x7FFF_FFFF
          }.freeze

          def self.included(base)
            base.extend(ClassMethods)
            base.extend(BodyArgument)
          end

          # Class macros.
          module ClassMethods
            def bounded_specs
              @bounded_specs ||= {}
            end

            def bounded(type, name, ends:, read_only: false, **params)
              bounded_specs[name] = { type: type, ends: ends, read_only: read_only, element: params[:type] }
              # A Symbol, not a lambda: BinData keeps field parameters on every
              # record, and a Proc there would make the record unmarshalable.
              present = :"bounded_#{name}_present?"
              define_method(present) { bounded_present?(name) }
              private present
              send(type, name, onlyif: present, **params)
              define_bounded_reader(name)
              define_bounded_writer(name) unless read_only
            end

            private

            def bounded_access
              @bounded_access ||= Module.new.tap { |access| prepend access }
            end

            def define_bounded_reader(name)
              bounded_access.define_method(name) do
                bounded_field!(name)
                value = super().snapshot
                value.is_a?(String) ? value.b : value
              end
            end

            def define_bounded_writer(name)
              bounded_access.define_method("#{name}=") do |value|
                bounded_field!(name)
                check_bounded_value(name, value)
                super(value)
              end
            end
          end

          def body
            to_binary_s.byteslice(8..) || "".b
          end

          def body=(value)
            read([i_type.to_i, n_size.to_i].pack("V2") + value.to_s.b)
          end

          def assign(val)
            return super unless val.respond_to?(:key?) && (val.key?(:body) || val.key?("body"))

            bytes = val.key?(:body) ? val[:body] : val["body"]
            super(val.reject { |key, _| key.to_s == "body" })
            self.body = bytes
          end

          private

          def do_read(io)
            @bounded_available = io.num_bytes_remaining
            @bounded_present = {}
            @bounded_open = true
            super
          end

          # Settled in field order while the record is read, then fixed.
          def bounded_present?(name)
            return true unless @bounded_present

            @bounded_present.fetch(name) do
              ends = self.class.bounded_specs.fetch(name).fetch(:ends)
              @bounded_open &&= (ends.is_a?(Proc) ? instance_exec(&ends) : ends) <= @bounded_available
              @bounded_present[name] = @bounded_open
            end
          end

          def bounded_field!(name)
            return if bounded_present?(name)

            raise ArgumentError, "#{name} lies outside the #{self.class.name.split('::').last} record"
          end

          # Count fields keep no setter: the spans they size are edited in place.
          def define_setter(klass, name, index)
            super unless klass.bounded_specs.dig(name, :read_only)
          end

          def check_bounded_value(name, value)
            spec = self.class.bounded_specs.fetch(name)
            case spec.fetch(:type)
            when :string then check_bounded_span(name, value)
            when :array then check_bounded_list(name, value, RANGES.fetch(spec.fetch(:element)))
            else check_bounded_integer(name, value, RANGES.fetch(spec.fetch(:type)))
            end
          end

          def check_bounded_integer(name, value, range)
            raise ArgumentError, "#{name} must be an Integer" unless value.is_a?(Integer)
            raise RangeError, "#{name} must fit its 32-bit field" unless range.cover?(value)
          end

          def check_bounded_span(name, value)
            length = public_send(name).bytesize
            return if value.is_a?(String) && value.bytesize == length

            raise ArgumentError, "#{name} must be a String of #{length} bytes"
          end

          def check_bounded_list(name, value, range)
            length = public_send(name).size
            raise ArgumentError, "#{name} must be an Array of #{length} Integers" unless value.is_a?(Array) && value.size == length

            value.each { |item| check_bounded_integer(name, item, range) }
          end

          # A NUL-terminated ANSI name, read as Windows-1252 (the ANSI code page
          # MS-EMF leaves to the writer).
          def ansi_text(bytes)
            raw = bytes.b
            raw.byteslice(0, raw.index("\0".b) || raw.bytesize).force_encoding(Encoding::Windows_1252)
               .encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          end

          # A NUL-terminated UTF-16LE name.
          def utf16_text(bytes)
            units = bytes.b.byteslice(0, bytes.bytesize & ~1).unpack("v*")
            units = units.take_while { |unit| unit != 0 }
            units.pack("v*").force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          end
        end
      end
    end
  end
end
