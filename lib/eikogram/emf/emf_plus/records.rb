# frozen_string_literal: true

module Eikogram
  module Emf
    module EmfPlus
      # Typed views over framed EMF+ records. Types without a class decode to
      # Records::Unknown, which keeps the frame so nothing is dropped.
      module Records
        autoload :Primitives, "eikogram/emf/emf_plus/records/primitives"
        autoload :Base, "eikogram/emf/emf_plus/records/base"
        autoload :Body, "eikogram/emf/emf_plus/records/body"
        autoload :Unknown, "eikogram/emf/emf_plus/records/unknown"
        autoload :Header, "eikogram/emf/emf_plus/records/header"
        autoload :EndOfFile, "eikogram/emf/emf_plus/records/end_of_file"
        autoload :Comment, "eikogram/emf/emf_plus/records/comment"
        autoload :GetDC, "eikogram/emf/emf_plus/records/get_dc"
        autoload :Object, "eikogram/emf/emf_plus/records/object"

        # Flag mixins shared by several record families.
        autoload :ShapeFlags, "eikogram/emf/emf_plus/records/shape_flags"
        autoload :FillBrush, "eikogram/emf/emf_plus/records/fill_brush"
        autoload :CombineModeFlags, "eikogram/emf/emf_plus/records/clip_transform_flags"
        autoload :PostMultiplyFlag, "eikogram/emf/emf_plus/records/clip_transform_flags"

        # Drawing and fill
        autoload :Clear, "eikogram/emf/emf_plus/records/clear"
        autoload :DrawRects, "eikogram/emf/emf_plus/records/draw_rects"
        autoload :DrawLines, "eikogram/emf/emf_plus/records/draw_lines"
        autoload :DrawEllipse, "eikogram/emf/emf_plus/records/draw_ellipse"
        autoload :DrawPie, "eikogram/emf/emf_plus/records/draw_pie"
        autoload :DrawArc, "eikogram/emf/emf_plus/records/draw_arc"
        autoload :DrawPath, "eikogram/emf/emf_plus/records/draw_path"
        autoload :DrawClosedCurve, "eikogram/emf/emf_plus/records/draw_closed_curve"
        autoload :DrawCurve, "eikogram/emf/emf_plus/records/draw_curve"
        autoload :DrawBeziers, "eikogram/emf/emf_plus/records/draw_beziers"
        autoload :FillRects, "eikogram/emf/emf_plus/records/fill_rects"
        autoload :FillPolygon, "eikogram/emf/emf_plus/records/fill_polygon"
        autoload :FillEllipse, "eikogram/emf/emf_plus/records/fill_ellipse"
        autoload :FillPie, "eikogram/emf/emf_plus/records/fill_pie"
        autoload :FillRegion, "eikogram/emf/emf_plus/records/fill_region"
        autoload :FillPath, "eikogram/emf/emf_plus/records/fill_path"
        autoload :FillClosedCurve, "eikogram/emf/emf_plus/records/fill_closed_curve"

        # State
        autoload :SetRenderingOrigin, "eikogram/emf/emf_plus/records/set_rendering_origin"
        autoload :SetAntiAliasMode, "eikogram/emf/emf_plus/records/set_anti_alias_mode"
        autoload :SetTextRenderingHint, "eikogram/emf/emf_plus/records/set_text_rendering_hint"
        autoload :SetTextContrast, "eikogram/emf/emf_plus/records/set_text_contrast"
        autoload :SetInterpolationMode, "eikogram/emf/emf_plus/records/set_interpolation_mode"
        autoload :SetPixelOffsetMode, "eikogram/emf/emf_plus/records/set_pixel_offset_mode"
        autoload :SetCompositingMode, "eikogram/emf/emf_plus/records/set_compositing_mode"
        autoload :SetCompositingQuality, "eikogram/emf/emf_plus/records/set_compositing_quality"
        autoload :Save, "eikogram/emf/emf_plus/records/save"
        autoload :Restore, "eikogram/emf/emf_plus/records/restore"
        autoload :BeginContainer, "eikogram/emf/emf_plus/records/begin_container"
        autoload :BeginContainerNoParams, "eikogram/emf/emf_plus/records/begin_container_no_params"
        autoload :EndContainer, "eikogram/emf/emf_plus/records/end_container"
        autoload :SetTSGraphics, "eikogram/emf/emf_plus/records/set_ts_graphics"

        # Clipping and transform
        autoload :ResetClip, "eikogram/emf/emf_plus/records/reset_clip"
        autoload :OffsetClip, "eikogram/emf/emf_plus/records/offset_clip"
        autoload :SetClipRect, "eikogram/emf/emf_plus/records/set_clip_rect"
        autoload :SetClipPath, "eikogram/emf/emf_plus/records/set_clip_path"
        autoload :SetClipRegion, "eikogram/emf/emf_plus/records/set_clip_region"
        autoload :SetTSClip, "eikogram/emf/emf_plus/records/set_ts_clip"
        autoload :SetWorldTransform, "eikogram/emf/emf_plus/records/set_world_transform"
        autoload :ResetWorldTransform, "eikogram/emf/emf_plus/records/reset_world_transform"
        autoload :MultiplyWorldTransform, "eikogram/emf/emf_plus/records/multiply_world_transform"
        autoload :TranslateWorldTransform, "eikogram/emf/emf_plus/records/translate_world_transform"
        autoload :ScaleWorldTransform, "eikogram/emf/emf_plus/records/scale_world_transform"
        autoload :RotateWorldTransform, "eikogram/emf/emf_plus/records/rotate_world_transform"
        autoload :SetPageTransform, "eikogram/emf/emf_plus/records/set_page_transform"

        # Text and image
        autoload :DrawString, "eikogram/emf/emf_plus/records/draw_string"
        autoload :DrawDriverString, "eikogram/emf/emf_plus/records/draw_driver_string"
        autoload :DrawImage, "eikogram/emf/emf_plus/records/draw_image"
        autoload :DrawImagePoints, "eikogram/emf/emf_plus/records/draw_image_points"
        autoload :SerializableObject, "eikogram/emf/emf_plus/records/serializable_object"

        module_function

        # The record class of every typed EMF+ record type, by type.
        # GLOBAL READ-ONLY: the table is data, so it is built once, deep-frozen
        # and shared with every Ractor.
        def registry
          Eikogram::Emf.read_only(self, :REGISTRY) do
            [
              Header, EndOfFile, Comment, GetDC, Object,
              Clear, DrawRects, DrawLines, DrawEllipse, DrawPie, DrawArc, DrawPath, DrawClosedCurve, DrawCurve, DrawBeziers,
              FillRects, FillPolygon, FillEllipse, FillPie, FillRegion, FillPath, FillClosedCurve,
              SetRenderingOrigin, SetAntiAliasMode, SetTextRenderingHint, SetTextContrast, SetInterpolationMode,
              SetPixelOffsetMode, SetCompositingMode, SetCompositingQuality, Save, Restore, BeginContainer,
              BeginContainerNoParams, EndContainer, SetTSGraphics,
              ResetClip, OffsetClip, SetClipRect, SetClipPath, SetClipRegion, SetTSClip,
              SetWorldTransform, ResetWorldTransform, MultiplyWorldTransform, TranslateWorldTransform,
              ScaleWorldTransform, RotateWorldTransform, SetPageTransform,
              DrawString, DrawDriverString, DrawImage, DrawImagePoints, SerializableObject
            ].to_h { |klass| [klass::TYPE, klass] }
          end
        end

        def decode(frame)
          registry.fetch(frame.type, Unknown).new(frame)
        end

        def decode_all(frames)
          frames.map { |frame| decode(frame) }
        end
      end
    end
  end
end
