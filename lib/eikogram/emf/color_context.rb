# frozen_string_literal: true

require "eikogram/emf/text/utf16"

module Eikogram
  module Emf
    # The ICM state in effect at each EMR record: the ICM mode, the active
    # logical color space and the ICC profile set by SetIcmProfileA/W.
    #
    # Eikogram::Emf::ColorContext.call(metafile) walks the EMR records in
    # order, keeps the color spaces created by CreateColorspace/CreateColorspaceW
    # in an object table keyed by handle, and follows SetIcmMode, SetColorspace,
    # DeleteColorspace, DeleteObject, SetIcmProfileA/W and SaveDC/RestoreDC.
    #
    # The Result maps each record offset to the Context the record runs under
    # (the state before the record's own change is applied). A DC starts with
    # ICM :off, no color space selected (nil: the default sRGB space) and no
    # profile. Deleting a handle removes it from the object table but leaves a
    # selected color space in effect, as GDI keeps a selected object alive.
    #
    # A handle that was never created or has been deleted, an unknown ICM mode,
    # a RestoreDC with no matching SaveDC and an unreadable record body give a
    # Diagnostic instead of an exception. WMF and EMF+ records are not tracked:
    # a WMF metafile gives an empty Result.
    module ColorContext
      # gamma: [red, green, blue] as stored (fixed point); endpoints: the
      # CIEXYZTRIPLE as [[x, y, z]] * 3 FXPT2DOT30 integers; type and intent are
      # symbols when known, else the stored integer.
      ColorSpace = Struct.new(:handle, :type, :intent, :gamma, :endpoints, :filename, :profile, keyword_init: true)
      Profile = Struct.new(:name, :data, keyword_init: true)
      Context = Struct.new(:icm_mode, :color_space, :profile, keyword_init: true)
      # code: :unknown_handle, :deleted_handle, :unknown_icm_mode, :invalid_restore or :truncated.
      Diagnostic = Struct.new(:code, :offset, :type_id, :handle, keyword_init: true)

      Result = Struct.new(:contexts, :diagnostics, keyword_init: true) do
        def [](offset) = contexts[offset]
      end

      EMR_SAVE_DC = 33
      EMR_RESTORE_DC = 34
      EMR_DELETE_OBJECT = 40
      EMR_SET_ICM_MODE = 98
      EMR_CREATE_COLORSPACE = 99
      EMR_SET_COLORSPACE = 100
      EMR_DELETE_COLORSPACE = 101
      EMR_SET_ICM_PROFILE_A = 112
      EMR_SET_ICM_PROFILE_W = 113
      EMR_CREATE_COLORSPACE_W = 122

      TRACKED = [EMR_SAVE_DC, EMR_RESTORE_DC, EMR_DELETE_OBJECT, EMR_SET_ICM_MODE, EMR_CREATE_COLORSPACE,
                 EMR_SET_COLORSPACE, EMR_DELETE_COLORSPACE, EMR_SET_ICM_PROFILE_A, EMR_SET_ICM_PROFILE_W,
                 EMR_CREATE_COLORSPACE_W].freeze
      ICM_QUERY = 3
      ICM_MODES = { 1 => :off, 2 => :on, 4 => :done_outside_dc }.freeze
      COLOR_SPACE_TYPES = { 0 => :calibrated_rgb, 0x73524742 => :srgb, 0x57696E20 => :windows_color_space }.freeze
      INTENTS = { 1 => :business, 2 => :graphics, 4 => :images, 8 => :abs_colorimetric }.freeze
      INITIAL = Context.new(icm_mode: :off, color_space: nil, profile: nil).freeze

      # Walks one metafile; the instance keeps the DC state between records.
      class Walker
        def initialize
          @state = INITIAL
          @spaces = {}
          @deleted = {}
          @saved = []
          @diagnostics = []
        end

        def call(records)
          contexts = {}
          records.each do |record|
            contexts[record.offset] = @state
            next unless TRACKED.include?(record.type_id)

            wire = record.respond_to?(:wire) ? record.wire : nil
            # Recovery keeps a damaged record as Raw bytes: its fields are unreadable.
            next note(:truncated, record) if wire.nil? || wire.is_a?(Emr::Binary::Records::Raw)

            apply(record, wire)
          rescue ArgumentError, RangeError
            note(:truncated, record)
          end
          Result.new(contexts: contexts.freeze, diagnostics: @diagnostics.each(&:freeze).freeze).freeze
        end

        private

        def apply(record, wire)
          case record.type_id
          when EMR_SET_ICM_MODE then set_icm_mode(record, wire.mode.to_i)
          when EMR_CREATE_COLORSPACE, EMR_CREATE_COLORSPACE_W then create(record.type_id, wire)
          when EMR_SET_COLORSPACE then select(record, wire.ih_cs)
          when EMR_DELETE_COLORSPACE then delete(record, wire.ih_cs, strict: true)
          when EMR_DELETE_OBJECT then delete(record, wire.ih_object.to_i, strict: false)
          when EMR_SET_ICM_PROFILE_A, EMR_SET_ICM_PROFILE_W then set_profile(record.type_id, wire)
          when EMR_SAVE_DC then @saved.push(@state)
          when EMR_RESTORE_DC then restore(record, wire.saved_dc.to_i)
          end
        end

        def set_icm_mode(record, mode)
          return if mode == ICM_QUERY

          symbol = ICM_MODES[mode]
          return note(:unknown_icm_mode, record) unless symbol

          update(icm_mode: symbol)
        end

        def create(type_id, wire)
          handle = wire.ih_cs
          space = color_space(type_id, wire, handle)
          @deleted.delete(handle)
          @spaces[handle] = space
        end

        def select(record, handle)
          space = @spaces[handle]
          return note(@deleted.key?(handle) ? :deleted_handle : :unknown_handle, record, handle) unless space

          update(color_space: space)
        end

        # DeleteObject may name any object, so only DeleteColorspace reports a
        # handle that holds no color space.
        def delete(record, handle, strict:)
          if @spaces.delete(handle)
            @deleted[handle] = true
          elsif strict
            note(@deleted.key?(handle) ? :deleted_handle : :unknown_handle, record, handle)
          end
        end

        def set_profile(type_id, wire)
          name = wire.cb_name.positive? ? decode_name(wire.name_bytes, wide: type_id == EMR_SET_ICM_PROFILE_W) : nil
          data = wire.cb_data.positive? ? wire.profile_bytes.freeze : nil
          update(profile: Profile.new(name: name, data: data).freeze)
        end

        # RestoreDC: a negative count is relative to the latest SaveDC, a
        # positive one is the 1-based index of an earlier SaveDC.
        def restore(record, count)
          index = count.negative? ? @saved.size + count : count - 1
          return note(:invalid_restore, record) unless index >= 0 && index < @saved.size

          @state = @saved[index]
          @saved.slice!(index..)
        end

        def update(**fields)
          @state = @state.dup.tap { |state| fields.each { |key, value| state[key] = value } }.freeze
        end

        def note(code, record, handle = nil)
          @diagnostics << Diagnostic.new(code: code, offset: record.offset, type_id: record.type_id, handle: handle)
          nil
        end

        def color_space(type_id, wire, handle)
          wide = type_id == EMR_CREATE_COLORSPACE_W
          ColorSpace.new(
            handle: handle,
            type: COLOR_SPACE_TYPES.fetch(wire.color_space_type, wire.color_space_type),
            intent: INTENTS.fetch(wire.intent, wire.intent),
            gamma: [wire.gamma_red, wire.gamma_green, wire.gamma_blue].freeze,
            endpoints: wire.endpoints_bytes.unpack("V9").each_slice(3).map(&:freeze).freeze,
            filename: decode_name(wire.filename_bytes, wide: wide),
            profile: wide && wire.cb_data.positive? ? wire.profile_bytes.freeze : nil
          ).freeze
        end

        # A NUL-terminated name, UTF-16LE for the W records and Windows-1252
        # for the A records; nil when empty.
        def decode_name(bytes, wide:)
          name = if wide
                   Text::Utf16.decode(bytes.unpack("v*").take_while(&:positive?).pack("v*")).string
                 else
                   bytes.b.split("\0", 2).first.to_s.encode(Encoding::UTF_8, Encoding::Windows_1252,
                                                            invalid: :replace, undef: :replace)
                 end
          name.empty? ? nil : name.freeze
        end
      end
      private_constant :Walker

      module_function

      def call(metafile)
        return Result.new(contexts: {}.freeze, diagnostics: [].freeze).freeze if metafile.format == :wmf

        Walker.new.call(metafile.records)
      end
    end
  end
end
