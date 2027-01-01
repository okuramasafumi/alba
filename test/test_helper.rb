# frozen_string_literal: true

unless RUBY_PLATFORM.start_with?('wasm')
  require 'simplecov'
  require 'simplecov-cobertura'

  SimpleCov.formatter = SimpleCov::Formatter::CoberturaFormatter if ENV['CI']
  SimpleCov.start do
    enable_coverage :branch
    primary_coverage :branch
  end
end

$LOAD_PATH.unshift File.expand_path('../lib', __dir__)
require 'alba'

# The browser invokes Minitest.run explicitly because the VM never exits.
require RUBY_PLATFORM.start_with?('wasm') ? 'minitest' : 'minitest/autorun'

class Minitest::Test # rubocop:disable Style/ClassAndModuleChildren
  def with_inflector(inflector = :active_support)
    original_inflector = Alba.inflector
    Alba.inflector = inflector
    yield
  ensure
    Alba.inflector = original_inflector
  end
end
