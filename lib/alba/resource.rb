# frozen_string_literal: true

require_relative 'association'
require_relative 'conditional_attribute'
require_relative 'constants'
require_relative 'type'
require_relative 'typed_attribute'
require_relative 'nested_attribute'
require_relative 'deprecation'
require_relative 'layout'

module Alba
  # This module represents what should be serialized
  module Resource
    # @!parse include InstanceMethods
    # @!parse extend ClassMethods
    INTERNAL_VARIABLES = RactorSupport.shareable({_attributes: {}, _key: nil, _key_for_collection: nil, _meta: nil, _transform_type: :none, _transforming_root_key: false, _key_transformation_cascade: true, _on_error: nil, _on_nil: nil, _layout: nil, _collection_key: nil, _helper: nil, _resource_methods: [], _select_arity: nil, _traits: {}}.freeze) # rubocop:disable Layout/LineLength
    private_constant :INTERNAL_VARIABLES

    WITHIN_DEFAULT = Object.new.freeze
    private_constant :WITHIN_DEFAULT

    EMPTY_HASH = {}.freeze
    private_constant :EMPTY_HASH

    SHAREABLE_HINT = 'Define the block in the class body and avoid captured local variables.'
    private_constant :SHAREABLE_HINT

    DSL_STATE_LABELS = {_attributes: 'attribute', _traits: 'trait'}.freeze
    private_constant :DSL_STATE_LABELS

    # `setup` method is meta-programmatically defined here for performance.
    # @api private
    def self.included(base) # rubocop:disable Metrics/MethodLength
      super
      raise_unless_main_ractor
      base.class_eval do
        # Initialize
        setup_method_body = +'private def _setup;'
        INTERNAL_VARIABLES.each do |name, initial|
          instance_variable_set(:"@#{name}", initial.dup) unless instance_variable_defined?(:"@#{name}")
          setup_method_body << "@#{name} = self.class.#{name};"
        end
        setup_method_body << 'end'
        class_eval(setup_method_body, __FILE__, __LINE__ + 1)
        instance_variable_set(:@_alba_encoder, Alba.encoder)
        define_method(:encode, Alba.encoder)
      end
      base.include InstanceMethods
      base.extend ClassMethods
    end

    # @api private
    def self.raise_unless_main_ractor
      return if RactorSupport.main?

      message = 'Resource classes cannot be defined inside a non-main Ractor. ' \
                'nested_attribute, traits and Alba.serialize with a block build classes at call time, ' \
                'so define resources in the main Ractor and call `ractor_shareable!` on them.'
      raise Alba::Error, message
    end

    # Instance methods
    module InstanceMethods
      attr_reader :object, :params

      # @param object [Object] the object to be serialized
      # @param params [Hash] user-given Hash for arbitrary data
      # @param within [Alba::WITHIN_DEFAULT, Hash, Array, nil, false, true]
      #   determines what associations to be serialized. If not set, it serializes all associations.
      # @param with_traits [Symbol, Array<Symbol>, nil] specified traits
      def initialize(object, params: EMPTY_HASH, within: WITHIN_DEFAULT, with_traits: nil)
        @object = object
        @params = params
        @within = within
        @with_traits = with_traits
        _setup
      end

      # Serialize object into JSON string
      #
      # @param root_key [Symbol, nil]
      # @param meta [Hash] metadata for this serialization
      # @return [String] serialized JSON string
      def serialize(root_key: nil, meta: EMPTY_HASH)
        serialize_with(as_json(root_key: root_key, meta: meta))
      end

      # For Rails compatibility
      # The first options is a dummy parameter
      #
      # @see #serialize
      # @see https://github.com/rails/rails/blob/7-0-stable/actionpack/lib/action_controller/metal/renderers.rb#L156
      def to_json(options = EMPTY_HASH, root_key: nil, meta: EMPTY_HASH)
        confusing_keys = [:only, :except]
        confusing_options = options.keys.select { |k| confusing_keys.include?(k.to_sym) }
        unless confusing_options.empty?
          confusing_options.sort!
          confusing_options.map! { |s| "\"#{s}\"" }
          message = "You passed #{confusing_options.join(' and ')} options but ignored. Please refer to the document: https://github.com/okuramasafumi/alba/blob/main/docs/rails.md"
          Kernel.warn(message)
        end
        serialize(root_key: root_key, meta: meta)
      end

      # Returns a Hash corresponding {#serialize}
      #
      # @param _options [Hash] dummy parameter for Rails compatibility
      # @param root_key [Symbol, nil]
      # @param meta [Hash] metadata for this serialization
      # @return [Hash]
      def as_json(_options = EMPTY_HASH, root_key: nil, meta: EMPTY_HASH)
        key = root_key.nil? ? fetch_key : root_key
        key = Alba.regularize_key(key)
        if key && !key.empty?
          h = {key => serializable_hash}
          hash_with_metadata(h, meta)
        else
          serializable_hash
        end
      end

      # A Hash for serialization
      #
      # @return [Hash]
      def serializable_hash
        Alba.collection?(@object) ? serializable_hash_for_collection : attributes_to_hash(@object, {})
      end
      alias to_h serializable_hash

      private

      def hash_from_traits(obj)
        return {} if @with_traits.nil?

        Array(@with_traits).each_with_object({}) do |trait, hash|
          body = @_traits.fetch(trait) { raise Alba::Error, "Trait not found: #{trait}" }
          resource_class = Class.new(self.class)
          resource_class.instance_variable_set(:@_attributes, {})
          resource_class.class_eval(&body)
          resource_class.transform_keys(@_transform_type) unless @_transform_type == :none
          hash.merge!(resource_class.new(obj, params: params, within: @within).serializable_hash)
        end
      end

      def serialize_with(hash)
        serialized_json = encode(hash)
        return serialized_json unless @_layout

        @_layout.dup.serialize(resource: self, serialized_json: serialized_json, binding: binding)
      end

      def hash_with_metadata(hash, meta)
        return hash if meta.empty? && @_meta&.last.nil?

        key, block = @_meta || :meta

        if key
          hash[key] = _metadata(block, meta)
        else
          _metadata(block, meta).each { |k, v| hash[k] = v }
        end
        hash
      end

      def _metadata(block, meta)
        block ? instance_eval(&block).merge(meta) : meta
      end

      def serializable_hash_for_collection
        if @_collection_key
          @object.to_h do |item|
            k = item.public_send(@_collection_key)
            key = Alba.regularize_key(k)
            [key, attributes_to_hash(item, {})]
          end
        else
          @object.map { |obj| attributes_to_hash(obj, {}) }
        end
      end

      # @return [String]
      def fetch_key
        k = Alba.collection?(@object) ? _key_for_collection : _key
        transforming_root_key? ? transform_key(k) : k
      end

      def _key_for_collection
        k = @_key_for_collection == true ? resource_name(pluralized: true) : @_key_for_collection
        Alba.regularize_key(k)
      end

      def _key
        k = @_key == true ? resource_name(pluralized: false) : @_key
        Alba.regularize_key(k)
      end

      def resource_name(pluralized: false)
        inflector = Alba.inflector
        raise Alba::Error, 'You must set inflector when setting root key as true.' unless inflector

        class_name = self.class.name
        raise Alba::Error, 'An anonymous resource class has no name to derive a root key from. Set the key explicitly.' unless class_name

        suffix = class_name.end_with?('Resource') ? 'Resource' : 'Serializer'
        name = inflector.demodulize(class_name).delete_suffix(suffix)
        underscore_name = inflector.underscore(name)
        pluralized ? inflector.pluralize(underscore_name) : underscore_name
      end

      def transforming_root_key?
        @_transforming_root_key
      end

      def attributes_to_hash(obj, hash)
        @_attributes.each do |key, attribute|
          set_key_and_attribute_body_from(obj, key, attribute, hash)
        rescue ::Alba::Error, FrozenError, TypeError
          raise
        rescue StandardError => e
          handle_error(e, obj, key, attribute, hash)
        end
        @with_traits.nil? ? hash : hash.merge!(hash_from_traits(obj))
      end

      # Default implementation for selecting attributes
      # Override this method to filter attributes based on key and value
      def select(_key, _value, _attribute)
        true
      end

      def set_key_and_attribute_body_from(obj, key, attribute, hash)
        key = transform_key(key)
        value = fetch_attribute(obj, key, attribute)
        # When `select` is not overridden, skip calling it for better performance
        return if !@_select_arity.nil? && !do_select(key, value, attribute)

        hash[key] = value unless Alba::REMOVE_KEY == value # rubocop:disable Style/YodaCondition
      end

      def do_select(key, value, attribute)
        # `select` can be overridden with both 2 and 3 parameters
        # Here we check the arity and build arguments accordingly
        args = @_select_arity == 3 ? [key, value, attribute] : [key, value]
        select(*args)
      end

      def handle_error(error, obj, key, attribute, hash)
        case (on_error = @_on_error || :raise)
        when :raise, nil then raise(error)
        when :nullify then hash[key] = nil
        when :ignore then nil
        when Proc
          key, value = on_error.call(error, obj, key, attribute, self.class)
          hash[key] = value unless Alba::REMOVE_KEY == key # rubocop:disable Style/YodaCondition
        else
          # :nocov:
          raise Alba::Error, 'Impossible path'
          # :nocov:
        end
      end

      def transform_key(key)
        return Alba.regularize_key(key) if @_transform_type == :none || key.nil? || key.empty? # We can skip transformation

        Alba.transform_key(key, transform_type: @_transform_type)
      end

      def fetch_attribute(obj, key, attribute) # rubocop:disable Metrics
        value = case attribute
                when Symbol then fetch_attribute_from_object_and_resource(obj, attribute)
                when Proc then instance_exec(obj, &attribute)
                when Alba::Association then yield_if_within(attribute.name.to_sym) { |within| attribute.to_h(obj, params: params, within: within) }
                when TypedAttribute then attribute.value(object: obj) { |attr| fetch_attribute(obj, key, attr) }
                when NestedAttribute then attribute.value(object: obj, params: params, within: @within)
                when ConditionalAttribute then attribute.with_passing_condition(resource: self, object: obj) { |attr| fetch_attribute(obj, key, attr) }
                  # :nocov:
                else raise ::Alba::Error, "Unsupported type of attribute: #{attribute.class}"
                  # :nocov:
                end
        nil_handler && value.nil? ? instance_exec(obj, key, attribute, &nil_handler) : value # steep:ignore
      end

      def fetch_attribute_from_object_and_resource(obj, attribute)
        _fetch_attribute_from_resource_first(obj, attribute)
      end

      def _fetch_attribute_from_object_first(obj, attribute)
        return obj.fetch(attribute) if obj.is_a?(Hash)

        obj.__send__(attribute)
      rescue NoMethodError, KeyError
        __send__(attribute, obj)
      end

      def _fetch_attribute_from_resource_first(obj, attribute)
        return obj.fetch(attribute) if obj.is_a?(Hash)

        if @_resource_methods.include?(attribute)
          __send__(attribute, obj)
        else
          obj.__send__(attribute)
        end
      rescue KeyError
        __send__(attribute, obj)
      end

      def nil_handler
        @_on_nil
      end

      def yield_if_within(association_name)
        within = check_within(association_name)
        within ? yield(within) : Alba::REMOVE_KEY
      end

      def check_within(association_name)
        case @within
        when WITHIN_DEFAULT then WITHIN_DEFAULT # Default value, doesn't check within tree
        when Hash then @within.fetch(association_name, nil) # Traverse within tree
        when Array then @within.find { |item| item.to_sym == association_name }
        when Symbol then @within == association_name
        when nil, true, false then false # Stop here
        else
          raise Alba::Error, "Unknown type for within option: #{@within.class}"
        end
      end
    end

    # Class methods
    module ClassMethods
      attr_reader(*INTERNAL_VARIABLES.keys)

      # This `method_added` is used for defining "resource methods"
      def method_added(method_name)
        return super if @_alba_binding_encoder

        case method_name
        when :select
          @_select_arity = instance_method(:select).arity
        when :_setup # noop
        else
          _resource_methods << method_name.to_sym
        end

        super
      end

      # @api private
      def inherited(subclass)
        super
        Resource.raise_unless_main_ractor
        subclass.instance_variable_set(:@_alba_encoder, instance_variable_get(:@_alba_encoder))
        INTERNAL_VARIABLES.each_key { |name| subclass.instance_variable_set(:"@#{name}", instance_variable_get(:"@#{name}").dup) }
      end

      # Freeze this class so that non-main Ractors can use it
      # Call it once after the class is fully defined. The class and its DSL state are frozen,
      # so DSL methods raise FrozenError afterwards. Resource classes used by associations are made shareable too.
      #
      # @raise [Alba::Error] if Ruby has no Ractor support or a block cannot be made shareable
      # @return [self]
      def ractor_shareable!
        raise Alba::Error, 'ractor_shareable! requires Ruby 3.4 or later' unless RactorSupport.aware?

        classes = collect_for_ractors([])
        classes.each(&:prepare_dsl_state)
        classes.each(&:freeze)
        self
      end

      # @api private
      def collect_for_ractors(seen)
        return seen if seen.include?(self) || (frozen? && Ractor.shareable?(@_attributes))

        seen << self
        associated_resource_classes.each { |klass| klass.collect_for_ractors(seen) }
        seen
      end

      # @api private
      def prepare_dsl_state
        rebind_encoder
        INTERNAL_VARIABLES.each_key { |name| make_dsl_state_shareable(name) }
      end

      def associated_resource_classes
        @_attributes.each_value.flat_map do |attribute|
          attribute.is_a?(Association) || attribute.is_a?(ConditionalAttribute) ? attribute.resource_classes : []
        end
      end
      private :associated_resource_classes

      def rebind_encoder
        encoder = make_shareable_or_raise(instance_variable_get(:@_alba_encoder), 'encoder')
        @_alba_binding_encoder = true
        define_method(:encode, encoder) # steep:ignore NoMethod
      ensure
        @_alba_binding_encoder = false
      end
      private :rebind_encoder

      def make_dsl_state_shareable(name)
        state = instance_variable_get(:"@#{name}")
        label = DSL_STATE_LABELS.fetch(name) { name.to_s.delete_prefix('_') }
        state.each { |key, value| make_shareable_or_raise(value, "#{label} :#{key}") } if state.is_a?(Hash)
        make_shareable_or_raise(state, label)
      end
      private :make_dsl_state_shareable

      def make_shareable_or_raise(value, label)
        RactorSupport.shareable(value)
      rescue ::Ractor::IsolationError => e
        raise Alba::Error, "#{inspect}: cannot make #{label} shareable (#{e.message}). #{SHAREABLE_HINT}"
      end
      private :make_shareable_or_raise

      # Defining methods for DSLs and disable parameter number check since for users' benefits increasing params is fine

      # Set multiple attributes at once
      #
      # @param attrs [Array<String, Symbol>]
      # @param if [Proc] condition to decide if it should serialize these attributes
      # @param attrs_with_types [Hash{Symbol, String => Array<Symbol, Proc>, Symbol}]
      #   attributes with name in its key and type and optional type converter in its value
      # @return [void]
      def attributes(*attrs, if: nil, **attrs_with_types)
        if_value = binding.local_variable_get(:if)
        assign_attributes(attrs, if_value)
        assign_attributes_with_types(attrs_with_types, if_value)
      end

      def assign_attributes(attrs, if_value)
        attrs.each do |attr_name|
          attr_name = attr_name.to_sym
          attr = if_value ? ConditionalAttribute.new(body: attr_name, condition: if_value) : attr_name
          @_attributes[attr_name] = attr
        end
      end
      private :assign_attributes

      def assign_attributes_with_types(attrs_with_types, if_value, &block)
        attrs_with_types.each do |attr_name, type_and_converter|
          attr_name = attr_name.to_sym
          type, type_converter = type_and_converter
          typed_attr = TypedAttribute.new(name: attr_name, type: type, converter: type_converter, &block)
          attr = if_value ? ConditionalAttribute.new(body: typed_attr, condition: if_value) : typed_attr
          @_attributes[attr_name] = attr
        end
      end
      private :assign_attributes_with_types

      # Set an attribute with the given block
      #
      # @param name [String, Symbol] key name
      # @param if [Proc] condition to decide if it should serialize these attributes
      # @param block [Block] the block called during serialization
      # @raise [ArgumentError] if block is absent
      # @return [void]
      def attribute(name = nil, if: nil, **name_with_type, &block)
        if_value = binding.local_variable_get(:if)
        raise ArgumentError, 'No block given in attribute method' unless block
        raise ArgumentError, 'You must specify either name or name with type' if name.nil? && name_with_type.empty?

        if name.nil?
          assign_attributes_with_types(name_with_type, if_value, &block)
        else # Symbol
          attr = if_value ? ConditionalAttribute.new(body: block, condition: if_value) : block
          @_attributes[name.to_sym] = attr
        end
      end

      # Set association
      #
      # @param name [String, Symbol] name of the association, used as key when `key` param doesn't exist
      # @param modifier [Proc, nil] a Proc to modify the association
      # @param resource [Class<Alba::Resource>, String, Proc, nil] representing resource for this association
      # @param serializer [Class<Alba::Resource>, String, Proc, nil] alias for `resource`
      # @param source [Proc, nil] a Proc to customize the association source
      # @param key [String, Symbol, nil] used as key when given
      # @param with_traits [Symbol, Array<Symbol>, nil] specified traits
      # @param params [Hash] params override for the association
      # @param options [Hash<Symbol, Proc>]
      # @option options [Proc, Symbol, nil] if a condition to decide if this association should be serialized
      #   When it's Proc, it's called to check condition
      #   When it's Symbol, it's treated as a method name on the Resource and the method is called
      # @param block [Block]
      # @return [void]
      # @see Alba::Association#initialize
      def association(name, modifier = nil, resource: nil, serializer: nil, source: nil, key: nil, with_traits: nil, params: EMPTY_HASH, **options, &block)
        resource ||= serializer
        transformation = @_key_transformation_cascade ? @_transform_type : :none
        assoc = Association.new(
          name: name, modifier: modifier, resource: resource, source: source, with_traits: with_traits,
          params: params, nesting: nesting, key_transformation: transformation, helper: @_helper,
          &block
        )
        @_attributes[key&.to_sym || name.to_sym] = options[:if] ? ConditionalAttribute.new(body: assoc, condition: options[:if]) : assoc
      end
      alias one association
      alias many association
      alias has_one association
      alias has_many association

      def nesting
        class_name = name
        return if class_name.nil?

        class_name.rpartition('::').first.then { |n| n.empty? ? nil : n }
      end
      private :nesting

      # Set a nested attribute with the given block
      #
      # @param name [String, Symbol] key name
      # @param options [Hash<Symbol, Proc>]
      # @option options [Proc] if a condition to decide if this attribute should be serialized
      # @param block [Block] the block called during serialization
      # @raise [ArgumentError] if block is absent
      # @return [void]
      def nested_attribute(name, **options, &block)
        raise ArgumentError, 'No block given in attribute method' unless block

        key_transformation = @_key_transformation_cascade ? @_transform_type : :none
        attribute = NestedAttribute.new(klass: self, key_transformation: key_transformation, &block)
        @_attributes[name.to_sym] = options[:if] ? ConditionalAttribute.new(body: attribute, condition: options[:if]) : attribute
      end
      alias nested nested_attribute

      # Set a trait
      #
      # @param name [String, Symbol] name of the trait
      # @param block [Block] the "content" of the trait
      # @raise [ArgumentError] if block is absent
      # @return [void]
      def trait(name, &block)
        raise ArgumentError, 'No block given in trait method' unless block

        name = name.to_sym
        @_traits[name] = block
      end

      # Set root key
      #
      # @param key [String, Symbol]
      # @param key_for_collection [String, Symbol]
      # @raise [NoMethodError] when key doesn't respond to `to_sym` method
      # @return [void]
      def root_key(key, key_for_collection = nil)
        @_key = key.to_sym
        @_key_for_collection = key_for_collection&.to_sym
      end

      # Set root key for collection
      #
      # @param key [String, Symbol]
      # @raise [NoMethodError] when key doesn't respond to `to_sym` method
      # @return [void]
      def root_key_for_collection(key)
        @_key = true
        @_key_for_collection = key.to_sym
      end

      # Set root key to true
      # @return [void]
      def root_key!
        @_key = true
        @_key_for_collection = true
      end

      # Set metadata
      # @return [void]
      def meta(key = :meta, &block)
        @_meta = [key, block]
      end

      # Set layout
      #
      # @param file [String] name of the layout file
      # @param inline [Proc] a proc returning JSON string or a Hash representing JSON
      # @return [void]
      def layout(file: nil, inline: nil)
        @_layout = Layout.new(file: file, inline: inline)
      end

      # Transform keys as specified type
      #
      # @param type [String, Symbol] one of `snake`, `:camel`, `:lower_camel`, `:dash` and `none`
      # @param root [Boolean] decides if root key also should be transformed
      # @param cascade [Boolean] decides if key transformation cascades into inline association
      #   Default is true but can be set false for old (v1) behavior
      # @raise [Alba::Error] when type is not supported
      # @return [void]
      def transform_keys(type, root: true, cascade: true)
        type = type.to_sym
        unless %i[none snake camel lower_camel dash].include?(type)
          # This should be `ArgumentError` but for backward compatibility it raises `Alba::Error`
          raise ::Alba::Error, "Unknown transform type: #{type}. Supported type are :camel, :lower_camel and :dash."
        end

        @_transform_type = type
        @_transforming_root_key = root
        @_key_transformation_cascade = cascade
      end

      # Transform keys as specified type AFTER the class is defined
      # Note that this is an experimental API and may be removed/changed
      #
      # @see #transform_keys
      def transform_keys!(type)
        dup.class_eval do
          transform_keys(type, root: @_transforming_root_key, cascade: @_key_transformation_cascade)

          if @_key_transformation_cascade
            # We need to update key transformation of associations and nested attributes
            @_attributes.each_value do |attr|
              attr.key_transformation = type if attr.is_a?(Association) || attr.is_a?(NestedAttribute)
            end
          end
          self # Return the new class
        end
      end

      # Sets key for collection serialization
      #
      # @param key [String, Symbol]
      # @return [void]
      def collection_key(key)
        @_collection_key = key.to_sym
      end

      # Set error handler
      # Defaults to raising errors when no handler is set.
      #
      # @param handler [Symbol] `:raise`, `:ignore` or `:nullify`
      # @param block [Block]
      # @return [void]
      def on_error(handler = nil, &block)
        raise ArgumentError, 'You cannot specify error handler with both Symbol and block' if handler && block
        raise ArgumentError, 'You must specify error handler with either Symbol or block' unless handler || block

        @_on_error = block || validated_error_handler(handler)
      end

      def validated_error_handler(handler)
        unless %i[raise ignore nullify].include?(handler)
          # For backward compatibility
          # TODO: Change this to ArgumentError
          raise Alba::Error, "Unknown error handler: #{handler}. It must be one of `:raise`, `:ignore` or `:nullify`."
        end

        handler
      end
      private :validated_error_handler

      # Set nil handler
      #
      # @param block [Block]
      # @return [void]
      def on_nil(&block)
        @_on_nil = block
      end

      # Define helper methods
      #
      # @param mod [Module] a module to extend
      # @return [void]
      def helper(mod = @_helper || Module.new, &block)
        mod.module_eval(&block) if block
        include(mod)
        extend(mod)

        @_helper = mod
      end

      # DSL for alias, purely for readability
      # @return [void]
      def prefer_resource_method!
        alias_method :fetch_attribute_from_object_and_resource, :_fetch_attribute_from_resource_first
      end

      # DSL for alias, purely for readability
      # @return [void]
      def prefer_object_method!
        alias_method :fetch_attribute_from_object_and_resource, :_fetch_attribute_from_object_first
      end
    end
  end

  Serializer = Resource
  public_constant :Serializer
end
