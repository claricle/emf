# frozen_string_literal: true

module Eikogram
  module Emf
    module Binary
      # BinData defines three singleton accessors per field on every instance,
      # which dominates allocation when a metafile holds tens of thousands of
      # records. The accessors depend only on the field's index, so they are
      # defined once per class on first instantiation and shared afterwards.
      module ClassFieldAccessors
        private

        def define_field_accessors
          klass = self.class
          return if klass.instance_variable_get(:@field_accessors_defined)

          get_parameter(:fields).each_with_index do |field, index|
            name = field.name_as_sym
            define_class_accessors(klass, name, index) if name
          end
          klass.instance_variable_set(:@field_accessors_defined, true)
        end

        def define_setter(klass, name, index)
          klass.define_method("#{name}=") { |val| assign_field_at(index, val) }
        end

        # The generic assignment; a class that can take one into the bytes it
        # is still made from overrides it.
        def assign_field_at(index, val)
          instantiate_obj_at(index) if @field_objs.nil? || @field_objs[index].nil?
          @field_objs[index].assign(val)
        end

        def define_class_accessors(klass, name, index)
          klass.define_method(name) do
            @field_objs&.at(index) || begin
              instantiate_obj_at(index)
              @field_objs[index]
            end
          end
          define_setter(klass, name, index)
          klass.define_method("#{name}?") do
            instantiate_obj_at(index) if @field_objs.nil? || @field_objs[index].nil?
            include_obj?(@field_objs[index])
          end
        end
      end
    end
  end
end
