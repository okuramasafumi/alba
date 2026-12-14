# frozen_string_literal: true

source 'https://rubygems.org'

# Specify your gem's dependencies in alba.gemspec
gemspec

minitest_version, simplecov_version, json_version = RUBY_VERSION >= '3.2.0' ? ['~> 6.0', '~> 1.0', '~> 3.0'] : ['~> 5.14', '~> 0.22.0', '~> 2.0']
gem 'activesupport', require: false # For backend
gem 'dry-inflector', require: false # For inflection
gem 'ffaker', require: false # For testing
gem 'json', json_version, require: false # Specified here so that version 2 is used for Ruby 3.1
gem 'minitest', minitest_version # For test
gem 'railties', require: false # For Rails integration testing
gem 'rake', '~> 13.0' # For test and automation
gem 'rubocop', '~> 1.93.0', require: false # For lint
gem 'rubocop-gem_dev', github: 'okuramasafumi/rubocop-gem_dev', require: false # For lint
gem 'rubocop-md', '~> 2.0', require: false # For lint
gem 'rubocop-minitest', '~> 0.41.0', require: false # For lint
gem 'rubocop-performance', '~> 1.27.0', require: false # For lint
gem 'rubocop-rake', '~> 0.7.1', require: false # For lint
gem 'simplecov', simplecov_version, require: false # For test coverage
gem 'simplecov-cobertura', require: false # For test coverage
gem 'yard', require: false # For documentation

# Bundler resolves excluded groups too; pbt 1.0 and Steep 2.1 require Ruby 3.3 or newer.
if RUBY_VERSION >= '3.3.0'
  group :pbt do
    gem 'pbt', '~> 1.0', require: false # For property-based testing
  end

  group :type do
    gem 'rbs', '~> 4.0', require: false # For type signatures
    gem 'steep', '~> 2.1', require: false # For type checking
  end
end

platforms :ruby do
  gem 'oj', '~> 3.11', require: false # For backend
  gem 'ruby-prof', require: false # For performance profiling
end
