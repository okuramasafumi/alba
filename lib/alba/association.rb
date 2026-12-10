# frozen_string_literal: true

module Alba
  # Representing association
  # @api private
  class Association
    @const_cache = {}
    class << self
      # cache for `const_get`
      attr_reader :const_cache
    end

    attr_reader :name

    # @param name [Symbol, String] name of the method to fetch association
    # @param modifier [Proc, nil] a Proc to modify the association
    # @param resource [Class<Alba::Resource>, Proc, String, Symbol, nil]
    #   a resource class for the association, a proc returning a resource class or a name of the resource
    # @param source [Proc, nil] a proc to specify the source of the association
    # @param with_traits [Symbol, Array<Symbol>, nil] specified traits
    # @param params [Hash] params override for the association
    # @param nesting [String] a namespace where source class is inferred with
    # @param key_transformation [Symbol] key transformation type
    # @param helper [Module] helper module to include
    # @param block [Block] used to define resource when resource arg is absent
    def initialize(
      name:,
      modifier: nil,
      resource: nil,
      source: nil,
      with_traits: nil,
      params: {},
      nesting: nil,
      key_transformation: :none,
      helper: nil,
      &block
    )
      @name = name
      @modifier = modifier
      @resource = resource || resource_from(nesting, key_transformation, block, helper)
      @source = source
      @with_traits = with_traits
      @params = params
    end

    # This is the same API in `NestedAttribute`
    #
    # @param type [String, Symbol] one of `snake`, `:camel`, `:lower_camel`, `:dash` and `none`
    # @return [void]
    def key_transformation=(type)
      constantize(@resource).transform_keys(type) unless @resource.is_a?(Proc)
    end

    # Recursively converts an object into a Hash
    #
    # @param target [Object] the object having an association method
    # @param within [Hash] determines what associations to be serialized. If not set, it serializes all associations.
    # @param params [Hash] user-given Hash for arbitrary data
    # @return [Hash]
    def to_h(target, within: nil, params: {})
      params = params.merge(@params)
      object = object_from(target, params)
      return if object.nil?

      if @resource.is_a?(Proc)
        return to_h_with_each_resource(object, within, params) if object.is_a?(Enumerable)

        @resource.call(object).new(object, within: within, params: params, with_traits: @with_traits).to_h
      else
        to_h_with_constantize_resource(object, within, params)
      end
    end

    # @return [Array<Class>] the resource class this association points to, resolving a String or Symbol name
    def resource_classes
      case @resource
      when Proc then []
      when Symbol, String then [Object.const_get(@resource)]
      else [constantize(@resource)]
      end
    end

    private

    def object_from(target, params)
      o = if @source
            target.instance_exec(params, &@source)
          else
            target.is_a?(Hash) ? target.fetch(@name) : target.__send__(@name)
          end
      o = @modifier.call(o, params, target) if @modifier
      o
    end

    def constantize(resource)
      case resource
      when Class
        resource
      when Symbol, String
        const_get_with_cache(resource)
      else
        raise Error, "Unexpected resource type: #{resource.class}"
      end
    end

    def const_get_with_cache(name)
      return Object.const_get(name) unless RactorSupport.main?

      self.class.const_cache.fetch(name) do
        self.class.const_cache[name] = Object.const_get(name)
      end
    end

    def resource_from(nesting, key_transformation, block, helper)
      if block
        Alba.resource_class(helper: helper, key_transformation: key_transformation, &block)
      elsif Alba.inflector
        Alba.infer_resource_class(@name, nesting: nesting)
      else
        raise ArgumentError, 'When Alba.inflector is nil, either resource or block is required'
      end
    end

    def to_h_with_each_resource(object, within, params)
      object.map do |item|
        @resource.call(item).new(item, within: within, params: params, with_traits: @with_traits).to_h
      end
    end

    def to_h_with_constantize_resource(object, within, params)
      constantize(@resource).new(object, params: params, within: within, with_traits: @with_traits).to_h
    end
  end
end
