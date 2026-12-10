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

  ENCODER = ->(hash) { JSON.generate(hash) }

  OBJECT = Ractor.make_shareable(User.new(1, 'ann', nil, [Post.new(1, 'a')])) if defined?(Ractor::Port)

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

  def serialize_in_ractor(resource_class)
    Ractor.new(resource_class) { |klass| klass.new(RactorFixtures::OBJECT).serialize }
          .value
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

  def test_encoder_assigned_before_the_resource_is_defined_is_rebound
    Alba.encoder = RactorFixtures::ENCODER
    klass = Class.new do
      include Alba::Resource

      attributes :id
    end
    Alba.make_shareable!(klass)

    assert_equal '{"id":1}', serialize_in_ractor(klass)
  end

  def test_named_association_resources_are_made_shareable
    child = Class.new do
      include Alba::Resource

      attributes :id, :title
    end
    RactorFixtures.const_set(:TmpChild, child)
    parent = Class.new do
      include Alba::Resource

      one :first, resource: 'RactorFixtures::TmpChild', source: proc { |_params| posts.first }
    end
    Alba.make_shareable!(parent)

    assert_equal '{"first":{"id":1,"title":"a"}}', serialize_in_ractor(parent)
  ensure
    RactorFixtures.__send__(:remove_const, :TmpChild) if RactorFixtures.const_defined?(:TmpChild)
  end

  def test_failed_ractor_shareable_raises_again_on_retry
    klass = Class.new do
      include Alba::Resource

      attributes :id
      captured = []
      on_nil { captured }
    end

    2.times { assert_raises(Alba::Error) { klass.ractor_shareable! } }
  end

  def test_dsl_methods_raise_after_ractor_shareable
    klass = Class.new { include Alba::Resource }
    klass.ractor_shareable!

    assert_raises(FrozenError) { klass.meta(:extra) { {a: 1} } }
    assert_raises(FrozenError) { klass.root_key(:x) }
  end

  def test_cyclic_associations_are_made_shareable
    a = Class.new { include Alba::Resource }
    b = Class.new { include Alba::Resource }
    a.one :b, resource: b
    b.one :a, resource: a

    assert_same a, a.ractor_shareable!
    assert_predicate b, :frozen?
  end

  def unshareable_resource
    Class.new do
      include Alba::Resource

      captured = []
      on_nil { captured }
    end
  end

  def test_retry_from_a_class_frozen_in_a_failed_cycle_checks_the_whole_graph
    a = Class.new { include Alba::Resource }
    b = Class.new { include Alba::Resource }
    bad = unshareable_resource
    a.one :b, resource: b
    a.one :c, resource: bad
    b.one :a, resource: a

    assert_raises(Alba::Error) { a.ractor_shareable! }
    assert_raises(Alba::Error) { b.ractor_shareable! }
    refute_predicate b, :frozen?
  end

  def test_retry_after_a_failed_association_does_not_raise_frozen_error
    bad = unshareable_resource
    parent = Class.new { include Alba::Resource }
    parent.one :child, resource: bad

    2.times { assert_raises(Alba::Error) { parent.ractor_shareable! } }
  end

  def test_attribute_named_encode_still_reads_the_target_after_ractor_shareable
    klass = Class.new do
      include Alba::Resource

      attributes :encode
    end
    target = Struct.new(:encode).new('original')
    klass.ractor_shareable!

    assert_equal '{"encode":"original"}', klass.new(target).serialize
    assert_empty klass._resource_methods
  end

  def test_ractor_shareable_prepares_the_class_the_name_resolves_to_now
    RactorFixtures.const_set(:TmpChild, Class.new { include Alba::Resource })
    parent = Class.new do
      include Alba::Resource

      many :kids, resource: 'RactorFixtures::TmpChild'
    end
    parent.new(Struct.new(:kids).new([])).serialize
    RactorFixtures.__send__(:remove_const, :TmpChild)
    replacement = Class.new { include Alba::Resource }
    RactorFixtures.const_set(:TmpChild, replacement)
    parent.ractor_shareable!

    assert_predicate replacement, :frozen?
  ensure
    RactorFixtures.__send__(:remove_const, :TmpChild) if RactorFixtures.const_defined?(:TmpChild)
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

class AssociationKeyTransformationTest < Minitest::Test
  def test_transform_keys_bang_works_after_a_named_association_is_serialized
    with_inflector(:dry) do
      RactorFixtures.const_set(
        :TmpKeyChild,
        Class.new do
          include Alba::Resource

          attributes :id, :title
        end
      )

      parent = Class.new do
        include Alba::Resource

        one :first, resource: 'RactorFixtures::TmpKeyChild', source: proc { |_params| posts.first }
      end
      parent.new(RactorFixtures::User.new(1, 'a', nil, [RactorFixtures::Post.new(1, 'a')])).serialize
      parent.transform_keys!(:camel)

      assert_equal '{"first":{"Id":1,"Title":"a"}}', parent.new(RactorFixtures::User.new(1, 'a', nil, [RactorFixtures::Post.new(1, 'a')])).serialize
    ensure
      RactorFixtures.__send__(:remove_const, :TmpKeyChild)
    end
  end
end
