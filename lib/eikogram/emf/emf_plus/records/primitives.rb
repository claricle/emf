# frozen_string_literal: true

module Eikogram
  module Emf
    module EmfPlus
      module Records
        # Shared EMF+ structures (MS-EMFPLUS 2.2.2). Record files require the ones
        # they use; the autoloads let callers reach any of them directly.
        module Primitives
          autoload :ARGB, "eikogram/emf/emf_plus/records/primitives/argb"
          autoload :Bitmap, "eikogram/emf/emf_plus/records/primitives/bitmap"
          autoload :BitmapData, "eikogram/emf/emf_plus/records/primitives/bitmap_data"
          autoload :BlendColors, "eikogram/emf/emf_plus/records/primitives/blend_colors"
          autoload :BlendFactors, "eikogram/emf/emf_plus/records/primitives/blend_factors"
          autoload :ByteReader, "eikogram/emf/emf_plus/records/primitives/byte_reader"
          autoload :CharacterRange, "eikogram/emf/emf_plus/records/primitives/character_range"
          autoload :CompressedImage, "eikogram/emf/emf_plus/records/primitives/compressed_image"
          autoload :FocusScaleData, "eikogram/emf/emf_plus/records/primitives/focus_scale_data"
          autoload :GraphicsVersion, "eikogram/emf/emf_plus/records/primitives/graphics_version"
          autoload :LanguageIdentifier, "eikogram/emf/emf_plus/records/primitives/language_identifier"
          autoload :Metafile, "eikogram/emf/emf_plus/records/primitives/metafile"
          autoload :Palette, "eikogram/emf/emf_plus/records/primitives/palette"
          autoload :Path, "eikogram/emf/emf_plus/records/primitives/path"
          autoload :PathPointType, "eikogram/emf/emf_plus/records/primitives/path_point_type"
          autoload :PathPointTypeRLE, "eikogram/emf/emf_plus/records/primitives/path_point_type_rle"
          autoload :Point, "eikogram/emf/emf_plus/records/primitives/point"
          autoload :PointArray, "eikogram/emf/emf_plus/records/primitives/point_array"
          autoload :PointF, "eikogram/emf/emf_plus/records/primitives/point_f"
          autoload :PointR, "eikogram/emf/emf_plus/records/primitives/point_r"
          autoload :Rect, "eikogram/emf/emf_plus/records/primitives/rect"
          autoload :RectArray, "eikogram/emf/emf_plus/records/primitives/rect_array"
          autoload :RectF, "eikogram/emf/emf_plus/records/primitives/rect_f"
          autoload :RegionNode, "eikogram/emf/emf_plus/records/primitives/region_node"
          autoload :RegionNodeChildNodes, "eikogram/emf/emf_plus/records/primitives/region_node_child_nodes"
          autoload :RegionNodePath, "eikogram/emf/emf_plus/records/primitives/region_node_path"
          autoload :RelativeCoordinate, "eikogram/emf/emf_plus/records/primitives/relative_coordinate"
          autoload :StringFormatData, "eikogram/emf/emf_plus/records/primitives/string_format_data"
          autoload :TransformMatrix, "eikogram/emf/emf_plus/records/primitives/transform_matrix"
        end
      end
    end
  end
end
