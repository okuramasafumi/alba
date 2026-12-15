# frozen_string_literal: true

require_relative '../test_helper'

class NestedAttributeTest < Minitest::Test
  class User
    attr_accessor :id, :name, :email, :city, :zipcode

    def initialize(id, name, email, city, zipcode)
      @id = id
      @name = name
      @email = email
      @city = city
      @zipcode = zipcode
    end
  end

  class UserResource
    include Alba::Resource

    root_key :user

    attributes :id

    nested_attribute :address do
      attributes :city, :zipcode
    end
  end

  def setup
    @original_inflector = Alba.inflector
    Alba.backend = nil
    Alba.inflector = :active_support

    @user = User.new(1, 'Masafumi OKURA', 'masafumi@example.com', 'Tokyo', '0000000')
  end

  def teardown
    Alba.inflector = @original_inflector
  end

  def test_nested_attribute_becomes_nested_hash
    assert_equal '{"user":{"id":1,"address":{"city":"Tokyo","zipcode":"0000000"}}}', UserResource.new(@user).serialize
  end

  class FooResource
    include Alba::Resource

    root_key :foo

    nested :bar do
      nested :baz do
        attribute :deep do
          42
        end
      end
    end
  end

  def test_deeply_nested_attribute
    assert_equal(
      '{"foo":{"bar":{"baz":{"deep":42}}}}',
      FooResource.new(nil).serialize
    )
  end

  Bar = Struct.new(:some_value)

  class BarResource
    include Alba::Resource

    transform_keys :camel

    nested_attribute :na do
      attributes :some_value
    end
  end

  def test_key_transformation_cascades_with_nested_attribute
    assert_equal(
      '{"Na":{"SomeValue":"foo"}}',
      BarResource.new(Bar.new('foo')).serialize
    )
  end

  def test_raising_error_without_block
    assert_raises(ArgumentError) do
      Class.new do
        include Alba::Resource

        nested_attribute :foo
      end
    end
  end

  class Bar2Resource
    include Alba::Resource

    transform_keys :camel, cascade: false

    nested_attribute :na do
      attributes :some_value
    end
  end

  def test_without_key_transformation_cascade
    assert_equal(
      '{"Na":{"some_value":"foo"}}',
      Bar2Resource.new(Bar.new('foo')).serialize
    )
  end

  class Bar3Resource
    include Alba::Resource

    nested_attribute :na, if: proc { |bar, _| bar.some_value == 'foo' } do
      attributes :some_value
    end
  end

  def test_conditional_nested_attribute
    assert_equal(
      '{"na":{"some_value":"foo"}}',
      Bar3Resource.new(Bar.new('foo')).serialize
    )
    assert_equal(
      '{}',
      Bar3Resource.new(Bar.new('foo!')).serialize
    )
  end

  module MyDSL
    def self.included(base)
      base.extend(ClassMethods)
    end

    module ClassMethods
      def my_dsl_method(name)
        # class-level DSL
      end
    end
  end

  class Bar4Resource
    include Alba::Resource

    helper MyDSL

    nested :details do
      my_dsl_method :baz # This should work
      attributes :some_value
    end
  end

  def test_class_method_style_helper_works_with_nested_attribute
    assert_equal(
      '{"details":{"some_value":"hello"}}',
      Bar4Resource.new(Bar.new(:hello)).serialize
    )
  end

  module SimpleHelper
    def simple_dsl_method(name)
      # class-level DSL
    end
  end

  class Bar5Resource
    include Alba::Resource

    helper SimpleHelper

    nested :details do
      simple_dsl_method :baz # This should work
      attributes :some_value
    end
  end

  def test_helper_works_with_nested_attribute
    assert_equal(
      '{"details":{"some_value":"hello"}}',
      Bar5Resource.new(Bar.new(:hello)).serialize
    )
  end

  class Bar6Resource
    include Alba::Resource

    nested_attribute :na do
      attributes :some_value
    end

    def some_value(_object)
      'From resource method'
    end
  end

  def test_nested_attribute_with_resource_method
    assert_equal(
      '{"na":{"some_value":"From resource method"}}',
      Bar6Resource.new(Bar.new('foo')).serialize
    )
  end

  def test_nested_attribute_block_is_evaluated_once_however_many_objects_are_serialized
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        evaluations += 1
        attributes :some_value
      end
    end
    bars = [Bar.new('foo'), Bar.new('bar'), Bar.new('baz')]

    assert_equal(
      '[{"na":{"some_value":"foo"}},{"na":{"some_value":"bar"}},{"na":{"some_value":"baz"}}]',
      resource_class.new(bars).serialize
    )
    assert_equal 1, evaluations
  end

  def test_nested_attribute_block_is_reevaluated_when_key_transformation_changes
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        attributes :some_value
      end
    end
    bar = Bar.new('foo')

    assert_equal '{"na":{"some_value":"foo"}}', resource_class.new(bar).serialize
    assert_equal '{"Na":{"SomeValue":"foo"}}', resource_class.transform_keys!(:camel).new(bar).serialize
  end

  def test_nested_attribute_block_is_evaluated_again_for_every_serialization
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        evaluations += 1
        attributes :some_value
      end
    end
    resource = resource_class.new(Bar.new('foo'))

    resource_class.new(Bar.new('foo')).serialize
    2.times { resource.serialize }

    assert_equal 3, evaluations
  end

  def test_nested_attribute_block_condition_follows_the_state_at_the_time_of_serialization
    with_value = true
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        attributes :some_value if with_value
      end
    end
    bar = Bar.new('foo')

    assert_equal '{"na":{"some_value":"foo"}}', resource_class.new(bar).serialize
    with_value = false
    assert_equal '{"na":{}}', resource_class.new(bar).serialize
  end

  def test_nil_handler_set_after_a_serialization_applies_to_the_nested_attribute
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        attributes :some_value
      end
    end
    bar = Bar.new(nil)

    assert_equal '{"na":{"some_value":null}}', resource_class.new(bar).serialize
    resource_class.on_nil { 'N/A' }
    assert_equal '{"na":{"some_value":"N/A"}}', resource_class.new(bar).serialize
  end

  def test_frozen_resource_serializes_its_nested_attribute
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        attributes :some_value
      end
    end

    assert_equal '{"na":{"some_value":"foo"}}', resource_class.new(Bar.new('foo')).freeze.serialize
  end

  def test_resource_frozen_with_everything_it_holds_after_a_serialization_serializes_again
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        evaluations += 1
        attributes :some_value
      end
    end
    resource = resource_class.new(Bar.new('foo'))
    resource.serialize
    resource.instance_variables.each { |name| resource.instance_variable_get(name).freeze }
    resource.freeze

    2.times { assert_equal '{"na":{"some_value":"foo"}}', resource.serialize }
    assert_equal 3, evaluations
  end

  def test_copy_of_a_resource_frozen_with_everything_it_holds_serializes
    resource_class = Class.new do
      include Alba::Resource

      nested_attribute :na do
        attributes :some_value
      end
    end
    resource = resource_class.new(Bar.new('foo'))
    resource.serialize
    resource.instance_variables.each { |name| resource.instance_variable_get(name).freeze }
    resource.freeze

    assert_equal '{"na":{"some_value":"foo"}}', resource.dup.serialize
  end

  def test_resource_method_named_like_an_object_predicate_is_serialized
    plain_resource_class = Class.new do
      include Alba::Resource

      attributes :frozen?

      def frozen?(bar)
        bar.some_value.nil?
      end
    end
    nesting_resource_class = Class.new(plain_resource_class) do
      nested_attribute :na do
        attributes :some_value
      end
    end
    bar = Bar.new('foo')

    assert_equal '{"frozen?":false}', plain_resource_class.new(bar).serialize
    assert_equal '{"frozen?":false,"na":{"some_value":"foo"}}', nesting_resource_class.new(bar).serialize
  end

  def test_nested_attribute_defined_after_the_resource_was_built_is_serialized
    resource_class = Class.new do
      include Alba::Resource

      attributes :some_value
    end
    resource = resource_class.new(Bar.new('foo'))
    resource_class.nested_attribute(:na) { attributes :some_value }

    assert_equal '{"some_value":"foo","na":{"some_value":"foo"}}', resource.serialize
  end
end
