import assert from 'node:assert/strict';
import test from 'node:test';
import { discordMessage, handleFeedback, MAX_TEXT, parseFeedback } from './feedback.js';

const message = {
  kind: 'bug',
  text: '  Map Local stops after a restart. @everyone  ',
  email: 'dev@example.com',
  appVersion: '1.5.0 (27)',
  osVersion: '26.1.0',
  arch: 'arm64',
};

function post(body) {
  return new Request('https://lens.whitehyun.com/api/feedback', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'CF-Connecting-IP': '203.0.113.9' },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  });
}

function discord(status = 204) {
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body) });
    return new Response(null, { status });
  };
  return calls;
}

test('a message goes to the webhook as one embed with no mentions', async () => {
  const calls = discord();
  const response = await handleFeedback(post(message), { DISCORD_FEEDBACK_WEBHOOK: 'https://discord.test/hook' });
  assert.equal(response.status, 200);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://discord.test/hook');
  assert.deepEqual(calls[0].body.allowed_mentions, { parse: [] });
  const [embed] = calls[0].body.embeds;
  assert.equal(embed.title, 'Bug report');
  assert.equal(embed.description, 'Map Local stops after a restart. @everyone');
  assert.deepEqual(embed.fields.map((field) => field.value), ['dev@example.com', '1.5.0 (27)', '26.1.0 (arm64)']);
});

test('the webhook address never reaches the app', async () => {
  discord();
  const response = await handleFeedback(post(message), { DISCORD_FEEDBACK_WEBHOOK: 'https://discord.test/hook' });
  assert.ok(!(await response.text()).includes('discord.test'));
});

test('only POST with a known kind and some text is accepted', async () => {
  const env = { DISCORD_FEEDBACK_WEBHOOK: 'https://discord.test/hook' };
  discord();
  assert.equal((await handleFeedback(new Request('https://x/api/feedback'), env)).status, 405);
  assert.equal((await handleFeedback(post('not json'), env)).status, 400);
  assert.equal((await handleFeedback(post({ ...message, kind: 'spam' }), env)).status, 400);
  assert.equal((await handleFeedback(post({ ...message, text: '   ' }), env)).status, 400);
  assert.equal((await handleFeedback(post({ ...message, text: 'x'.repeat(MAX_TEXT + 1) }), env)).status, 400);
  assert.equal((await handleFeedback(post({ ...message, email: 'not an address' }), env)).status, 400);
});

test('the reply address is optional and odd versions are dropped', () => {
  const { value } = parseFeedback({ ...message, email: '', appVersion: '<script>' });
  assert.equal(value.email, null);
  assert.equal(value.appVersion, 'unknown');
  assert.equal(discordMessage(value).embeds[0].fields[0].value, '—');
});

test('the rate limiter turns a busy address away before Discord is called', async () => {
  const calls = discord();
  const env = {
    DISCORD_FEEDBACK_WEBHOOK: 'https://discord.test/hook',
    FEEDBACK_LIMITER: { limit: async ({ key }) => ({ success: key !== '203.0.113.9' }) },
  };
  const response = await handleFeedback(post(message), env);
  assert.equal(response.status, 429);
  assert.equal(calls.length, 0);
});

test('without the secret the relay says it is not set up', async () => {
  const response = await handleFeedback(post(message), {});
  assert.equal(response.status, 503);
});
