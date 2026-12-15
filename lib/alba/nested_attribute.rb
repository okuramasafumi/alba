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

    # @param object [Object] the object being serialized
    # @param params [Hash] params Hash inherited from Resource
    # @param within [Object, nil, false, true] determines what associations to be serialized. If not set, it serializes all associations.
    # @return [Hash] hash serialized from running the class body in the object
    def value(object:, params:, within:)
      resource_class.new(object, params: params, within: within).serializable_hash
    end

    # @return [Alba::NestedAttribute] a copy that builds its resource class once, to serialize many objects with
    def memoized
      Memoized.new(klass: @klass, key_transformation: @key_transformation, &@block) # steep:ignore
    end

    private

    def resource_class
      resource_class = Class.new(@klass)
      resource_class.instance_variable_set(:@_attributes, {}) # reset
      resource_class.transform_keys(@key_transformation)
      resource_class.class_eval(&@block)
      resource_class
    end

    # A nested attribute that keeps the resource class it built
    class Memoized < NestedAttribute
      private

      def resource_class
        @resource_class ||= super
      end
    end
  end
end
