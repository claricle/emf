# frozen_string_literal: true

module Eikogram
  module Emf
    module Wmf
      autoload :Parser, "eikogram/emf/wmf/parser"
      autoload :Serializer, "eikogram/emf/wmf/serializer"
      autoload :Binary, "eikogram/emf/wmf/binary"
      autoload :Dib, "eikogram/emf/wmf/dib"
      autoload :Bitmap16, "eikogram/emf/wmf/dib"
      autoload :BitmapImage, "eikogram/emf/wmf/dib"
      autoload :EscapeViews, "eikogram/emf/wmf/escape_views"
      autoload :EmbeddedEmf, "eikogram/emf/wmf/embedded_emf"
      autoload :Evidence, "eikogram/emf/wmf/evidence"
      autoload :Recovery, "eikogram/emf/wmf/recovery"
    end
  end
end
