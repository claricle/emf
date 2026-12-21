# frozen_string_literal: true

require_relative "emf_plus_generated_fixtures"

module Eikogram
  module Emf
    module SpecSupport
      # Helpers for comparing Eikogram::Emf::Native::EmfPlusStream with the Ruby Stream.
      module EmfPlusNativeStreamSupport
        module_function

        # Flag-only records have a typed empty body.
        EMPTY_BODY = %i[EndOfFile GetDC ResetClip ResetWorldTransform SetAntiAliasMode SetClipPath SetClipRegion
                        SetCompositingMode SetCompositingQuality SetInterpolationMode SetPixelOffsetMode SetTextContrast
                        SetTextRenderingHint].freeze
        DRAWING = %i[DrawArc DrawBeziers DrawClosedCurve DrawCurve DrawEllipse DrawImage DrawImagePoints DrawLines DrawPath
                     DrawPie DrawRects FillClosedCurve FillEllipse FillPath FillPie FillPolygon FillRects FillRegion].freeze

        FAMILY_BY_CLASS = {
          Eikogram::Emf::EmfPlus::Records::Header => :header,
          Eikogram::Emf::EmfPlus::Records::Clear => :clear,
          Eikogram::Emf::EmfPlus::Records::SetRenderingOrigin => :rendering_origin,
          Eikogram::Emf::EmfPlus::Records::BeginContainer => :begin_container,
          Eikogram::Emf::EmfPlus::Records::Save => :stack_index,
          Eikogram::Emf::EmfPlus::Records::Restore => :stack_index,
          Eikogram::Emf::EmfPlus::Records::EndContainer => :stack_index,
          Eikogram::Emf::EmfPlus::Records::BeginContainerNoParams => :stack_index,
          Eikogram::Emf::EmfPlus::Records::SetWorldTransform => :matrix,
          Eikogram::Emf::EmfPlus::Records::MultiplyWorldTransform => :matrix,
          Eikogram::Emf::EmfPlus::Records::TranslateWorldTransform => :pair,
          Eikogram::Emf::EmfPlus::Records::ScaleWorldTransform => :pair,
          Eikogram::Emf::EmfPlus::Records::OffsetClip => :pair,
          Eikogram::Emf::EmfPlus::Records::RotateWorldTransform => :scalar,
          Eikogram::Emf::EmfPlus::Records::SetPageTransform => :scalar,
          Eikogram::Emf::EmfPlus::Records::SetClipRect => :clip_rect,
          Eikogram::Emf::EmfPlus::Records::Object => :object,
          Eikogram::Emf::EmfPlus::Records::SerializableObject => :effect,
          Eikogram::Emf::EmfPlus::Records::SetTSGraphics => :ts_graphics,
          Eikogram::Emf::EmfPlus::Records::DrawString => :text,
          Eikogram::Emf::EmfPlus::Records::DrawDriverString => :text,
          Eikogram::Emf::EmfPlus::Records::SetTSClip => :ts_clip,
          Eikogram::Emf::EmfPlus::Records::Comment => :opaque,
          Eikogram::Emf::EmfPlus::Records::Unknown => :opaque,
          **EMPTY_BODY.to_h { |name| [Eikogram::Emf::EmfPlus::Records.const_get(name), :empty] },
          **DRAWING.to_h { |name| [Eikogram::Emf::EmfPlus::Records.const_get(name), :drawing] }
        }.freeze

        ROLE_TYPES = { brush: 1, pen: 2, path: 3, region: 4, image: 5, font: 6, string_format: 7, image_attributes: 8 }.freeze

        def fixture_paths
          Dir.glob("spec/fixtures/**/*.emf")
        end

        def ruby_parse(bytes)
          previous = ENV.fetch("EMF_BACKEND", nil)
          ENV["EMF_BACKEND"] = "ruby"
          Eikogram::Emf.parse(bytes)
        ensure
          ENV["EMF_BACKEND"] = previous
        end

        # nil for the corrupted corpus files Ruby itself rejects.
        def try_parse(bytes)
          ruby_parse(bytes)
        rescue Eikogram::Emf::Error
          nil
        end

        def view(stream)
          { segments: stream.segments.map do |segment|
            [segment.record_index, segment.payload_range, segment.payload, segment.unframed, segment.tail, segment.dirty?]
          end,
            records: stream.records.map do |handle|
              located = handle.record.respond_to?(:frame) ? handle.record.frame : handle.record
              [handle.record.class, handle.record.to_binary, located.offset, located.comment_index,
               handle.segment_index, handle.offset, handle.stream_index]
            end,
            gaps: stream.entries.select(&:gap?).map(&:range),
            errors: stream.errors.map { |error| [error.class.name, error.message] }, dirty: stream.dirty?, stale: stream.stale? }
        end

        # [kind, required object type, frame index, raw id, actual object type] per unresolved reference.
        def native_diagnostics(stream)
          stream.reference_diagnostics.map do |d|
            [d.kind, d.object_type, d.frame_index, d.id, d.actual_type]
          end
        end

        def ruby_diagnostics(stream)
          stream.records.flat_map do |handle|
            stream.resolve(handle).filter_map do |resolution|
              diagnostic = resolution.diagnostic or next
              actual = diagnostic.kind == :wrong_type ? stream.objects.lookup(resolution.raw_id, at: handle.stream_index).object_type : 0
              [diagnostic.kind, ROLE_TYPES.fetch(resolution.role), handle.stream_index, resolution.raw_id, actual]
            end
          end
        end

        # A FillRects of one integer rectangle; `brush` is an object ID or, with `solid`, an ARGB color.
        def fill(brush, solid: false)
          body = [brush, 1].pack("V2") + [0, 0, 1, 1].pack("s<4")
          EmfPlusGeneratedFixtures.record(0x400A, body, flags: 0x4000 | (solid ? 0x8000 : 0))
        end
      end
    end
  end
end
