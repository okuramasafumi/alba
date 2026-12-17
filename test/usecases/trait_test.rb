# frozen_string_literal: true

require_relative '../test_helper'

class TraitTest < Minitest::Test
  User = Struct.new(:id, :name, :email, :profile)
  Profile = Struct.new(:user_id, :bio, :status)

  class UserResource
    include Alba::Resource

    attributes :id

    trait :name_and_email do
      attributes :name, :email
    end
  end

  class ProfileResource
    include Alba::Resource

    attributes :bio

    trait :with_status do
      attributes :status
    end
  end

  def setup
    @user = User.new(1, 'Masafumi OKURA', 'masafumi@example.com')
    @user.profile = Profile.new(1, 'Software Engineer at Example Corp', :active)
  end

  def test_it_does_not_return_in_trait_if_not_specified
    assert_equal(
      '{"id":1}',
      UserResource.new(@user).serialize
    )
  end

  def test_it_returns_in_trait_if_specified
    assert_equal(
      '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"}',
      UserResource.new(@user, with_traits: :name_and_email).serialize
    )
    assert_equal(
      '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"}',
      UserResource.new(@user, with_traits: [:name_and_email]).serialize
    )
  end

  def test_traits_for_collection
    users = [
      User.new(1, 'Foo', 'foo@example.org'),
      User.new(2, 'Bar', 'bar@example.org')
    ]
    assert_equal(
      '[{"id":1},{"id":2}]',
      UserResource.new(users).serialize
    )
    assert_equal(
      '[{"id":1,"name":"Foo","email":"foo@example.org"},{"id":2,"name":"Bar","email":"bar@example.org"}]',
      UserResource.new(users, with_traits: :name_and_email).serialize
    )
    assert_equal(
      '[{"id":1,"name":"Foo","email":"foo@example.org"},{"id":2,"name":"Bar","email":"bar@example.org"}]',
      UserResource.new(users, with_traits: [:name_and_email]).serialize
    )
  end

  class UserResource2 < UserResource
    trait :another_trait do
      attribute :special_attribute do
        42
      end
    end
  end

  def test_it_returns_multiple_traits_including_inherited
    assert_equal(
      '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com","special_attribute":42}',
      UserResource2.new(@user, with_traits: [:name_and_email, :another_trait]).serialize
    )
    assert_equal(
      '{"id":1,"special_attribute":42}',
      UserResource2.new(@user, with_traits: :another_trait).serialize
    )
  end

  def test_it_raises_error_if_trait_not_found
    err = assert_raises(Alba::Error) do
      UserResource.new(@user, with_traits: :not_found).serialize
    end
    assert_match(/Trait not found: not_found/, err.message)
  end

  class UserResourceWithProfile < UserResource
    trait :with_profile do
      one :profile, resource: ProfileResource, with_traits: :with_status
    end
  end

  def test_it_works_with_association_with_traits
    assert_equal(
      '{"id":1,"profile":{"bio":"Software Engineer at Example Corp","status":"active"}}',
      UserResourceWithProfile.new(@user, with_traits: :with_profile).serialize
    )
  end

  class UserResourceWithInstanceMethod < UserResource
    trait :formatted_name do
      attribute :formatted_name do
        format_name
      end
    end

    private

    def format_name
      "Mr./Ms. #{object.name}"
    end
  end

  def test_it_works_with_instance_method_in_trait
    assert_equal(
      '{"id":1,"formatted_name":"Mr./Ms. Masafumi OKURA"}',
      UserResourceWithInstanceMethod.new(@user, with_traits: :formatted_name).serialize
    )
  end

  module FormatNameExtension
    def format_name
      "Mr./Ms. #{object.name}"
    end
  end

  class UserResourceWithExtension < UserResource
    include FormatNameExtension

    trait :formatted_name do
      attribute :formatted_name do
        format_name
      end
    end
  end

  def test_it_works_with_extension_in_trait
    assert_equal(
      '{"id":1,"formatted_name":"Mr./Ms. Masafumi OKURA"}',
      UserResourceWithExtension.new(@user, with_traits: :formatted_name).serialize
    )
  end

  class UserResourceWithOverride
    include Alba::Resource

    attributes :id, :name

    trait :with_uppercased_name do
      attribute :name do |user|
        user.name.upcase
      end
    end

    trait :with_greeting do
      attribute :greeting do |user|
        "Hello, #{user.name}!"
      end
    end
  end

  def test_multiple_traits_with_override_order_independent
    assert_equal(
      '{"id":1,"name":"MASAFUMI OKURA","greeting":"Hello, Masafumi OKURA!"}',
      UserResourceWithOverride.new(@user, with_traits: [:with_uppercased_name, :with_greeting]).serialize
    )
    assert_equal(
      '{"id":1,"name":"MASAFUMI OKURA","greeting":"Hello, Masafumi OKURA!"}',
      UserResourceWithOverride.new(@user, with_traits: [:with_greeting, :with_uppercased_name]).serialize
    )
  end

  def test_single_trait_with_attribute_override
    assert_equal(
      '{"id":1,"name":"MASAFUMI OKURA"}',
      UserResourceWithOverride.new(@user, with_traits: [:with_uppercased_name]).serialize
    )
  end

  def test_trait_does_not_include_base_attributes
    assert_equal(
      '{"id":1,"name":"Masafumi OKURA","greeting":"Hello, Masafumi OKURA!"}',
      UserResourceWithOverride.new(@user, with_traits: [:with_greeting]).serialize
    )
  end

  def test_trait_body_is_evaluated_once_for_a_collection
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :counted do
        evaluations += 1
        attributes :name
      end
    end
    users = [@user, User.new(2, 'Foo', 'foo@example.com'), User.new(3, 'Bar', 'bar@example.com')]

    assert_equal(
      '[{"id":1,"name":"Masafumi OKURA"},{"id":2,"name":"Foo"},{"id":3,"name":"Bar"}]',
      resource_class.new(users, with_traits: :counted).serialize
    )
    assert_equal 1, evaluations
  end

  def test_trait_body_is_evaluated_again_for_every_new_resource
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :counted do
        evaluations += 1
        attributes :name
      end
    end

    3.times { resource_class.new(@user, with_traits: :counted).serialize }

    assert_equal 3, evaluations
  end

  def test_trait_body_condition_follows_the_state_at_the_time_of_serialization
    with_name = true
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :optional_name do
        attributes :name if with_name
      end
    end

    assert_equal '{"id":1,"name":"Masafumi OKURA"}', resource_class.new(@user, with_traits: :optional_name).serialize
    with_name = false
    assert_equal '{"id":1}', resource_class.new(@user, with_traits: :optional_name).serialize
  end

  def test_each_trait_of_a_collection_is_evaluated_once
    evaluations = Hash.new(0)
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :with_name do
        evaluations[:with_name] += 1
        attributes :name
      end

      trait :with_email do
        evaluations[:with_email] += 1
        attributes :email
      end
    end
    users = [@user, User.new(2, 'Foo', 'foo@example.com')]

    assert_equal(
      '[{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"},{"id":2,"name":"Foo","email":"foo@example.com"}]',
      resource_class.new(users, with_traits: %i[with_name with_email]).serialize
    )
    assert_equal({with_name: 1, with_email: 1}, evaluations)
  end

  def test_trait_of_an_associated_collection_is_evaluated_once_per_parent
    evaluations = 0
    comment_resource = Class.new do
      include Alba::Resource

      attributes :id

      trait :with_name do
        evaluations += 1
        attributes :name
      end
    end
    post_resource = Class.new do
      include Alba::Resource

      attributes :id
      many :comments, resource: comment_resource, with_traits: :with_name
    end
    post = Struct.new(:id, :comments)
    comments = [User.new(1, 'Foo'), User.new(2, 'Bar'), User.new(3, 'Baz')]
    posts = [post.new(1, comments), post.new(2, comments)]

    post_resource.new(posts).serialize

    assert_equal 2, evaluations
  end

  def test_trait_method_reads_each_object_of_a_collection
    users = [@user, User.new(2, 'Foo', 'foo@example.com')]

    assert_equal(
      '[{"id":1,"formatted_name":"Mr./Ms. Masafumi OKURA"},{"id":2,"formatted_name":"Mr./Ms. Foo"}]',
      UserResourceWithInstanceMethod.new(users, with_traits: :formatted_name).serialize
    )
  end

  def test_traits_assigned_after_the_resource_was_built_are_serialized
    resource = UserResource.new(@user)
    resource.instance_variable_set(:@with_traits, :name_and_email)

    assert_equal '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"}', resource.serialize
  end

  def test_frozen_resource_serializes_with_a_trait
    resource = UserResource.new(@user, with_traits: :name_and_email).freeze

    assert_equal '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"}', resource.serialize
  end

  def test_resource_frozen_after_traits_were_assigned_to_it_serializes
    resource = UserResource.new(@user)
    resource.instance_variable_set(:@with_traits, :name_and_email)
    resource.freeze

    assert_equal '{"id":1,"name":"Masafumi OKURA","email":"masafumi@example.com"}', resource.serialize
  end

  def test_resource_frozen_with_everything_it_holds_serializes_with_a_trait
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :with_name do
        attributes :name
      end
    end
    resource = resource_class.new(@user, with_traits: :with_name)
    resource.instance_variables.each { |name| resource.instance_variable_get(name).freeze }
    resource.freeze

    assert_equal '{"id":1,"name":"Masafumi OKURA"}', resource.serialize
  end

  def test_resource_frozen_with_everything_it_holds_after_a_serialization_serializes_again
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :counted do
        evaluations += 1
        attributes :name
      end
    end
    resource = resource_class.new(@user, with_traits: :counted)
    resource.serialize
    resource.instance_variables.each { |name| resource.instance_variable_get(name).freeze }
    resource.freeze

    2.times { assert_equal '{"id":1,"name":"Masafumi OKURA"}', resource.serialize }
    assert_equal 3, evaluations
  end

  def test_copy_of_a_resource_frozen_with_everything_it_holds_serializes
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :with_name do
        attributes :name
      end
    end
    resource = resource_class.new(@user, with_traits: :with_name)
    resource.serialize
    resource.instance_variables.each { |name| resource.instance_variable_get(name).freeze }
    resource.freeze

    assert_equal '{"id":1,"name":"Masafumi OKURA"}', resource.dup.serialize
  end

  def test_resource_method_named_like_an_object_predicate_is_serialized
    resource_class = Class.new do
      include Alba::Resource

      attributes :id, :frozen?

      trait :with_name do
        attributes :name
      end

      def frozen?(user)
        user.name.nil?
      end
    end

    assert_equal '{"id":1,"frozen?":false}', resource_class.new(@user).serialize
    assert_equal '{"id":1,"frozen?":false,"name":"Masafumi OKURA"}', resource_class.new(@user, with_traits: :with_name).serialize
  end

  def test_resource_serialized_twice_evaluates_its_trait_body_each_time
    evaluations = 0
    resource_class = Class.new do
      include Alba::Resource

      attributes :id

      trait :counted do
        evaluations += 1
        attributes :name
      end
    end
    resource = resource_class.new(@user, with_traits: :counted)

    2.times { resource.serialize }

    assert_equal 2, evaluations
  end
end
