# frozen_string_literal: true

require_relative 'test_helper'

Warning[:experimental] = false if Warning.respond_to?(:[]=)

module RactorFixtures
  User = Struct.new(:id, :first_name, :email, :posts)
  Post = Struct.new(:id, :title)

  Helpers = Module.new do
    def shout(str)
      str.upcase
    end
  end

  class PostResource
    include Alba::Resource

    attributes :id, :title
  end

  class UserResource
    include Alba::Resource

    helper Helpers
    root_key :user, :users
    attributes :id
    attributes first_name: String
    attribute(:shout) { |user| shout(user.first_name) }
    attributes :email, if: proc { |user| !user.email.nil? }
    one :first_post, resource: PostResource, source: proc { |_params| posts.first }
    many :posts, resource: 'RactorFixtures::PostResource'
    many :inline_posts, source: proc { |_params| posts } do
      attributes :title
      attribute(:doubled) { |post| post.title * 2 }
    end
    on_nil { 'N/A' }
    on_error :raise
    meta { {count: 1} }
    transform_keys :lower_camel
  end

  class LayoutResource
    include Alba::Resource

    attributes :id
    layout inline: proc { {data: serializable_hash} }
  end

  class NestedResource
    include Alba::Resource

    nested_attribute(:info) { attributes :id }
  end

  class TraitResource
    include Alba::Resource

    attributes :id
    trait(:t) { attributes :title }
  end

  class AdminResource < UserResource
    attributes :email
  end

  OBJECT = Ractor.make_shareable(User.new(1, 'ann', nil, [Post.new(1, 'a')]))

  def self.serialize_all
    [
      UserResource.new(OBJECT).serialize,
      UserResource.new([OBJECT]).serialize,
      LayoutResource.new(OBJECT).serialize,
      AdminResource.new(OBJECT).serialize
    ]
  end
end

class RactorTest < Minitest::Test
  def setup
    skip 'Ractor::Port is not available' unless defined?(Ractor::Port)
  end

  def teardown
    Alba.reset!
  end

  def in_ractor(&block)
    Ractor.new(&block).value
  end

  def test_resources_serialize_in_a_non_main_ractor
    with_inflector(:dry) do
      classes = [RactorFixtures::PostResource, RactorFixtures::UserResource, RactorFixtures::LayoutResource, RactorFixtures::AdminResource]
      Alba.make_shareable!(*classes)
      expected = RactorFixtures.serialize_all
      actual = in_ractor { RactorFixtures.serialize_all }

      assert_equal expected, actual
      assert_includes actual.first, '"firstName":"ann"'
    end
  end

  def test_alba_serialize_with_a_resource_class_in_a_non_main_ractor
    Alba.make_shareable!(RactorFixtures::PostResource)

    actual = in_ractor { Alba.serialize(RactorFixtures::Post.new(1, 'a'), with: RactorFixtures::PostResource) }

    assert_equal '{"id":1,"title":"a"}', actual
  end

  def test_subclass_of_a_frozen_class_stays_mutable
    parent = Class.new { include Alba::Resource }
    parent.attributes :id
    parent.ractor_shareable!
    child = Class.new(parent)
    child.attributes :title

    assert_raises(FrozenError) { parent.attributes :title }
    assert_equal '{"id":1,"title":"a"}', child.new(RactorFixtures::Post.new(1, 'a')).serialize
  end

  def test_ractor_shareable_raises_for_a_block_defined_outside_the_class_body
    outside = proc { |object| [object.id] }
    klass = Class.new { include Alba::Resource }
    klass.attribute(:foo, &outside)

    error = assert_raises(Alba::Error) { klass.ractor_shareable! }

    assert_match(/#{Regexp.escape(klass.inspect)}: cannot make attribute :foo shareable.*Define the block in the class body/, error.message)
  end

  def test_ractor_shareable_raises_for_a_block_capturing_a_local_variable
    klass = Class.new do
      include Alba::Resource

      captured = []
      attribute(:foo) { |_object| captured }
    end

    error = assert_raises(Alba::Error) { klass.ractor_shareable! }
    assert_match(/attribute :foo.*variable 'captured'/, error.message)
  end

  def test_ractor_shareable_names_non_attribute_blocks
    klass = Class.new { include Alba::Resource }
    klass.on_nil(&proc { 'x' })

    error = assert_raises(Alba::Error) { klass.ractor_shareable! }
    assert_includes error.message, 'on_nil'
  end

  def test_make_shareable_raises_for_an_unshareable_encoder
    Alba.encoder = proc { |hash| JSON.generate(hash) }
    error = assert_raises(Alba::Error) { Alba.make_shareable! }
    assert_includes error.message, 'encoder'
  end

  def test_unsupported_forms_raise_a_clear_error_in_a_non_main_ractor
    Alba.make_shareable!(RactorFixtures::PostResource)
    RactorFixtures::NestedResource.ractor_shareable!
    RactorFixtures::TraitResource.ractor_shareable!

    messages = in_ractor do
      post = RactorFixtures::Post.new(1, 'a')
      [
        -> { RactorFixtures::NestedResource.new(post).serialize },
        -> { RactorFixtures::TraitResource.new(post, with_traits: :t).serialize },
        -> { Alba.serialize(post) { attributes :id } }
      ].map do |call|
        call.call
        nil
      rescue Alba::Error => e
        e.message
      end
    end

    assert(messages.all? { |m| m&.start_with?('Resource classes cannot be defined inside a non-main Ractor') })
  end
end
