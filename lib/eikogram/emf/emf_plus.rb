# frozen_string_literal: true

module Eikogram
  module Emf
    module EmfPlus
      autoload :Parser, "eikogram/emf/emf_plus/parser"
      autoload :Serializer, "eikogram/emf/emf_plus/serializer"
      autoload :Binary, "eikogram/emf/emf_plus/binary"
      autoload :Frame, "eikogram/emf/emf_plus/frame"
      autoload :Records, "eikogram/emf/emf_plus/records"
      autoload :ObjectChain, "eikogram/emf/emf_plus/object_chain"
      autoload :ObjectTable, "eikogram/emf/emf_plus/object_table"
      autoload :Objects, "eikogram/emf/emf_plus/objects"
      autoload :Effects, "eikogram/emf/emf_plus/effects"
      autoload :Stream, "eikogram/emf/emf_plus/stream"
      autoload :StaleStreamError, "eikogram/emf/error"
      autoload :Links, "eikogram/emf/emf_plus/links"
    end
  end
end
