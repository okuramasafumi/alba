# frozen_string_literal: true

module Alba
  # Representing nested attribute
  # @api private
  class NestedAttribute
    # Setter for key_transformation, used when it's changed after class definition
    attr_writer :key_transformation

    # @param klass [Class<Alba::Resource>] the parent for this nested attribute
    # @param key_transformation [Symbol] determines how to transform keys
    # @param block [Proc] class body
    def initialize(klass:, key_transformation: :none, &block)
      @klass = klass
      @key_transformation = key_transformation
      @block = block
    end

    # @return [Class<Alba::Resource>] a new resource class holding what the block declares
    def build_resource_class
      resource_class = Class.new(@klass)
      resource_class.instance_variable_set(:@_attributes, {}) # reset
      resource_class.transform_keys(@key_transformation)
      resource_class.class_eval(&@block)
      resource_class
    end
  end
end
