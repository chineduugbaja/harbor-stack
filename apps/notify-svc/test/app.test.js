'use strict';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { createServer } = require('../src/app');

let server;
let base;
const logged = [];
const realWrite = process.stdout.write.bind(process.stdout);

before(async () => {
  process.stdout.write = (chunk, ...rest) => {
    if (String(chunk).startsWith('{')) {
      logged.push(JSON.parse(chunk));
      return true;
    }
    return realWrite(chunk, ...rest);
  };
  server = createServer();
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  process.stdout.write = realWrite;
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
});

const waitForLog = () => new Promise((resolve) => setImmediate(resolve));

test('GET /health returns ok', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { status: 'ok', service: 'notify-svc' });
});

test('GET /notify is accepted', async () => {
  const res = await fetch(`${base}/notify`);
  assert.equal(res.status, 202);
  assert.equal((await res.json()).status, 'accepted');
});

test('logs exactly one structured line per request', async () => {
  const before = logged.length;
  await (await fetch(`${base}/health`, { headers: { 'x-amzn-trace-id': 'Root=1-abc' } })).text();
  await waitForLog();
  const lines = logged.slice(before);
  assert.equal(lines.length, 1);
  assert.equal(lines[0].msg, 'request');
  assert.equal(lines[0].path, '/health');
  assert.equal(lines[0].status, 200);
  assert.equal(lines[0].request_id, 'Root=1-abc');
  assert.equal(typeof lines[0].duration_ms, 'number');
});

test('unknown path is 404 and still logged', async () => {
  const before = logged.length;
  const res = await fetch(`${base}/nope`);
  assert.equal(res.status, 404);
  await res.text();
  await waitForLog();
  assert.equal(logged.slice(before)[0].status, 404);
});

test('non-GET is 405', async () => {
  const res = await fetch(`${base}/notify`, { method: 'POST' });
  assert.equal(res.status, 405);
  assert.equal(res.headers.get('allow'), 'GET, HEAD');
});
