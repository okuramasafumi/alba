# frozen_string_literal: true

require 'bundler/gem_tasks'
require 'rake/testtask'

if ENV['BUNDLE_GEMFILE'] == File.expand_path('Gemfile') || ENV['BUNDLE_GEMFILE'].empty? || ENV['BUNDLE_GEMFILE'].nil?
  ENV['BUNDLE_GEMFILE'] = File.expand_path('Gemfile')
end

Rake::TestTask.new(:test) do |t|
  t.libs << 'test'
  t.libs << 'lib'
  file_list = if ENV['BUNDLE_GEMFILE'] == File.expand_path('Gemfile')
                FileList['test/**/*_test.rb'].exclude('test/pbt/**/*_test.rb')
              else
                FileList['test/dependencies/test_dependencies.rb']
              end
  t.test_files = file_list
end

Rake::TestTask.new(:pbt) do |t|
  t.description = 'Run property-based tests'
  t.libs << 'test'
  t.libs << 'lib'
  t.test_files = FileList['test/pbt/**/*_test.rb']
end

begin
  require 'steep'
  require 'rbs'
rescue LoadError
  puts 'Steep or RBS is not installed. Skipping type check tasks.'
end

desc 'Run Steep type checking'
task :steep do
  puts 'Running Steep type check...'
  result = system('bundle', 'exec', 'steep', 'check')
  exit(1) unless result
end

desc 'Run RBS validation'
task :rbs do
  puts 'Validating RBS signatures...'
  result = system('bundle', 'exec', 'rbs', 'validate')
  exit(1) unless result
end

desc 'Run all type checks'
task typecheck: [:rbs, :steep]

namespace :typecheck do
  desc 'Run Steep type checking against examples'
  task :examples do
    puts 'Running Steep type check for examples...'
    result = system('bundle', 'exec', 'steep', 'check', '--steepfile=examples/Steepfile')
    exit(1) unless result
  end
end

task default: :test
