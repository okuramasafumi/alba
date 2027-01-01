import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright-core';

const dist = 'test/wasm/node_modules/@ruby/4.0-wasm-wasi/dist';
const gems = ['minitest', 'activesupport', 'dry-inflector', 'concurrent-ruby', 'i18n', 'tzinfo', 'ffaker'];
const gemPaths = JSON.parse(execFileSync('bundle', ['exec', 'ruby', '-rjson', '-e',
  'puts JSON.generate(ARGV.to_h { |name| [name, Gem.loaded_specs.fetch(name).full_require_paths.first] })',
  ...gems]));

function sources(root, include) {
  const files = readdirSync(root, { recursive: true, withFileTypes: true })
    .filter(entry => entry.isFile())
    .map(entry => join(entry.parentPath, entry.name).slice(root.length + 1))
    .filter(include).sort();
  return Object.fromEntries(files.map(file => [file, readFileSync(join(root, file), 'utf8')]));
}

const lib = sources('lib', file => file.endsWith('.rb'));
// Rails needs bigdecimal, which is absent from the stock browser VM.
const test = sources('test', file => !file.startsWith('pbt/') && file !== 'dependencies/railties_test.rb' &&
  /\.(rb|erb)$/.test(file));
const dependencies = Object.fromEntries(gems.map(name => [
  name, sources(gemPaths[name], file => name === 'ffaker' || file.endsWith('.rb'))
]));

const browser = await chromium.launch({ channel: 'chrome' });
try {
  console.log('Chrome', browser.version());
  const page = await browser.newPage();
  page.on('console', message => console.log(message.text()));
  await page.addScriptTag({ path: join(dist, 'browser.umd.js') });
  await page.route('https://alba.invalid/ruby.wasm', route => route.fulfill({
    path: join(dist, 'ruby+stdlib.wasm'),
    contentType: 'application/wasm',
    headers: { 'Access-Control-Allow-Origin': '*' }
  }));

  await page.evaluate(async lib => {
    const module = await WebAssembly.compileStreaming(fetch('https://alba.invalid/ruby.wasm'));
    // Pass file contents as Ruby string literals without interpolating embedded Ruby code.
    const literal = value => JSON.stringify(value).replaceAll('#', '\\#');
    window.boot = async (trees = {}) => {
      const { vm } = await window['ruby-wasm-wasi'].DefaultRubyVM(module);
      vm.eval('require "fileutils"; require "stringio"; $stdout = StringIO.new');
      for (const [dir, files] of Object.entries({ ...trees, lib })) {
        vm.eval(`$LOAD_PATH.unshift(${literal('/' + dir)})`);
        for (const [file, contents] of Object.entries(files)) {
          const path = literal('/' + dir + '/' + file);
          vm.eval(`FileUtils.mkdir_p(File.dirname(${path})); File.write(${path}, ${literal(contents)})`);
        }
      }
      return vm;
    };
  }, lib);

  console.log('Running Minitest without Rails integration');
  const passed = await page.evaluate(async trees => {
    const vm = await window.boot(trees);
    console.log(vm.eval('RUBY_DESCRIPTION').toString());
    try {
      return vm.eval(`
        ENV['MT_CPU'] = '1'
        ENV['MT_NO_PLUGINS'] = '1'
        require 'test_helper'
        files = Dir['/test/**/*_test.rb']
        raise 'No test files found' if files.empty?
        files.each { |file| require file }
        Minitest.run([])
      `).toString();
    } finally {
      console.log(vm.eval('$stdout.string').toString());
    }
  }, { ...dependencies, test });
  assert.equal(passed, 'true', 'Minitest failed');

  const examples = sources('examples', file => file.endsWith('.rb'));
  assert.ok(Object.keys(examples).length, 'No examples found');
  for (const [file, source] of Object.entries(examples)) {
    console.log('Comparing', file);
    const expected = execFileSync('ruby', ['-Ilib', join('examples', file)], { encoding: 'utf8' });
    const actual = await page.evaluate(async code => {
      const vm = await window.boot();
      vm.eval(code);
      return vm.eval('$stdout.string').toString();
    }, source);
    assert.equal(actual, expected, file);
  }
  console.log(Object.keys(examples).length, 'examples matched native Ruby');
} finally {
  await browser.close();
}
