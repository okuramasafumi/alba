# Browser tests

From the repository root, with the Ruby bundle installed, Node.js 22+ and Google Chrome available, run

```sh
npm ci --prefix test/wasm --ignore-scripts
node test/wasm/run.mjs
```

The runner loads local sources and selected gems into ruby.wasm in headless Chrome.
It runs the regular Minitest suite serially without coverage. Rails integration
is excluded at load time because the browser build lacks BigDecimal. The tests
for Oj, ActiveSupport JSON and threading report skips. Property tests remain
in the separate native CI job.

Each Ruby example runs in a fresh VM with only Alba and the standard library.
Its output must match native Ruby exactly, so keep examples deterministic.
