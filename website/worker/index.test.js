import assert from 'node:assert/strict';
import test from 'node:test';
import worker from './index.js';

function call(path, init = { method: 'POST', body: '{}' }) {
  return worker.fetch(new Request(`https://lens.whitehyun.com${path}`, init), {});
}

test('each relay answers on its own path', async () => {
  assert.equal((await call('/api/feedback')).status, 503);
  assert.equal((await call('/api/sentry-alert')).status, 503);
});

test('any other /api path is not found', async () => {
  assert.equal((await call('/api/sentry-alerts')).status, 404);
});
