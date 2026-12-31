import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import test from 'node:test';
import { deliver, discordAlert, githubIssueURL, handleSentryAlert, parseAlert, parseIssue } from './sentry-alert.js';

const secret = 'client-secret';
const env = { SENTRY_CLIENT_SECRET: secret, DISCORD_ALERTS_WEBHOOK: 'https://discord.test/alerts' };

const alert = {
  action: 'triggered',
  installation: { uuid: '00000000-0000-0000-0000-000000000000' },
  data: {
    event: {
      event_id: '0000000000000000000000000000000a',
      issue_id: '6012345678',
      web_url: 'https://lens-3g.sentry.io/issues/6012345678/events/0000000000000000000000000000000a/',
      title: 'EXC_BAD_ACCESS: @everyone KERN_INVALID_ADDRESS',
      culprit: 'LensCore in ProxyServer.start()',
      level: 'fatal',
      release: 'com.whitehyun.Lens@1.5.0+27',
      metadata: { type: 'EXC_BAD_ACCESS', value: 'KERN_INVALID_ADDRESS' },
      tags: [
        ['environment', 'production'],
        ['level', 'fatal'],
        ['process', 'core'],
      ],
    },
    triggered_rule: 'Send a notification for high priority issues',
  },
};

function sign(body, key = secret) {
  return createHmac('sha256', key).update(body).digest('hex');
}

function post(body, { resource = 'event_alert', signature } = {}) {
  const raw = typeof body === 'string' ? body : JSON.stringify(body);
  const headers = { 'Content-Type': 'application/json', 'Sentry-Hook-Resource': resource };
  const value = signature === undefined ? sign(raw) : signature;
  if (value !== null) headers['Sentry-Hook-Signature'] = value;
  return new Request('https://lens.whitehyun.com/api/sentry-alert', { method: 'POST', headers, body: raw });
}

function discord(...responses) {
  const calls = [];
  const queue = responses.length ? responses : [{ status: 204 }];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body) });
    const { status, headers, body } = queue[Math.min(calls.length, queue.length) - 1];
    return new Response(body ?? null, { status, headers });
  };
  return calls;
}

function context() {
  const pending = [];
  return { pending, waitUntil: (promise) => pending.push(promise) };
}

test('a signed alert answers at once and reaches Discord as one linked embed', async () => {
  const calls = discord();
  const ctx = context();
  const response = await handleSentryAlert(post(alert), env, ctx);
  assert.equal(response.status, 200);
  assert.equal(ctx.pending.length, 1);
  assert.equal(await ctx.pending[0], true);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://discord.test/alerts?with_components=true');
  assert.equal(calls[0].body.username, 'Lens Alerts');
  assert.deepEqual(calls[0].body.allowed_mentions, { parse: [] });
  const [embed] = calls[0].body.embeds;
  assert.equal(embed.title, 'EXC_BAD_ACCESS: @everyone KERN_INVALID_ADDRESS');
  assert.equal(embed.description, 'LensCore in ProxyServer.start()');
  assert.equal(embed.url, alert.data.event.web_url);
  assert.deepEqual(
    embed.fields.map((field) => [field.name, field.value]),
    [
      ['Level', 'fatal'],
      ['Release', 'com.whitehyun.Lens@1.5.0+27'],
      ['Environment', 'production'],
      ['Process', 'core'],
      ['Rule', 'Send a notification for high priority issues'],
    ],
  );
});

test('a missing, malformed or wrong signature is turned away before Discord is called', async () => {
  const calls = discord();
  assert.equal((await handleSentryAlert(post(alert, { signature: null }), env)).status, 401);
  assert.equal((await handleSentryAlert(post(alert, { signature: 'not hex' }), env)).status, 401);
  const raw = JSON.stringify(alert);
  assert.equal((await handleSentryAlert(post(alert, { signature: sign(raw, 'other') }), env)).status, 401);
  assert.equal((await handleSentryAlert(post(`${raw} `, { signature: sign(raw) }), env)).status, 401);
  assert.equal(calls.length, 0);
});

test("the integration's installation events are accepted and dropped", async () => {
  const calls = discord();
  const installation = { action: 'created', data: { installation: { uuid: 'x' } } };
  assert.equal((await handleSentryAlert(post(installation, { resource: 'installation' }), env)).status, 200);
  assert.equal(calls.length, 0);
});

test('only POST with a signed JSON object is accepted', async () => {
  discord();
  const get = new Request('https://lens.whitehyun.com/api/sentry-alert');
  assert.equal((await handleSentryAlert(get, env)).status, 405);
  assert.equal((await handleSentryAlert(post('not json'), env)).status, 400);
  assert.equal((await handleSentryAlert(post('[]'), env)).status, 400);
  assert.equal((await handleSentryAlert(post('null'), env)).status, 400);
  const huge = post('x'.repeat(1024 * 1024 + 1));
  assert.equal((await handleSentryAlert(huge, env)).status, 413);
});

test('a body without Content-Length is cut off once it passes the cap', async () => {
  discord();
  let pulled = 0;
  const endless = new ReadableStream({
    pull(controller) {
      pulled += 1;
      controller.enqueue(new Uint8Array(256 * 1024));
    },
  });
  const request = new Request('https://lens.whitehyun.com/api/sentry-alert', {
    method: 'POST',
    body: endless,
    duplex: 'half',
  });
  assert.equal((await handleSentryAlert(request, env)).status, 413);
  assert.ok(pulled <= 6);
});

test('an unreachable Discord is logged, not thrown', async () => {
  globalThis.fetch = async () => {
    throw new TypeError('fetch failed');
  };
  const logged = [];
  const original = console.error;
  console.error = (message) => logged.push(message);
  try {
    assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), false);
    assert.equal((await handleSentryAlert(post(alert), env)).status, 200);
  } finally {
    console.error = original;
  }
  assert.equal(logged.length, 2);
});

test('without both secrets the relay says it is not set up', async () => {
  const calls = discord();
  assert.equal((await handleSentryAlert(post(alert), {})).status, 503);
  assert.equal((await handleSentryAlert(post(alert), { SENTRY_CLIENT_SECRET: secret })).status, 503);
  assert.equal(calls.length, 0);
});

test('a Discord failure is logged without the webhook address, and Sentry still gets 200', async () => {
  const calls = discord({ status: 500 });
  const logged = [];
  const original = console.error;
  console.error = (message) => logged.push(message);
  try {
    const ctx = context();
    assert.equal((await handleSentryAlert(post(alert), env, ctx)).status, 200);
    assert.equal(await ctx.pending[0], false);
  } finally {
    console.error = original;
  }
  assert.equal(calls.length, 1);
  assert.equal(logged.length, 1);
  assert.ok(!logged.some((line) => line.includes('discord.test')));
});

test('a card Discord refuses goes out once more without its buttons', async () => {
  const calls = discord({ status: 400 }, { status: 204 });
  const original = console.error;
  console.error = () => {};
  try {
    const ctx = context();
    assert.equal((await handleSentryAlert(post(alert), env, ctx)).status, 200);
    assert.equal(await ctx.pending[0], true);
  } finally {
    console.error = original;
  }
  assert.equal(calls.length, 2);
  assert.ok(calls[0].body.components);
  assert.equal(calls[1].body.components, undefined);
  assert.deepEqual(calls[1].body.embeds, calls[0].body.embeds);
});

test("a short rate limit is waited out once, from the header or Discord's body", async () => {
  let calls = discord({ status: 429, headers: { 'Retry-After': '0' } }, { status: 204 });
  assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), true);
  assert.equal(calls.length, 2);

  calls = discord({ status: 429, body: JSON.stringify({ retry_after: 0.01 }) }, { status: 204 });
  assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), true);
  assert.equal(calls.length, 2);

  const original = console.error;
  console.error = () => {};
  try {
    calls = discord({ status: 429, headers: { 'Retry-After': '0' } });
    assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), false);
    assert.equal(calls.length, 2);

    calls = discord({ status: 429, headers: { 'Retry-After': '60' } }, { status: 204 });
    assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), false);
    assert.equal(calls.length, 1);

    calls = discord({ status: 429, body: 'busy' }, { status: 204 });
    assert.equal(await deliver(env.DISCORD_ALERTS_WEBHOOK, '{}'), false);
    assert.equal(calls.length, 1);
  } finally {
    console.error = original;
  }
});

test('the title falls back to the exception, then the message, then the culprit', () => {
  const { event } = alert.data;
  const only = (fields) => parseAlert({ data: { event: fields } }).title;
  assert.equal(only({ metadata: event.metadata, culprit: event.culprit }), 'EXC_BAD_ACCESS: KERN_INVALID_ADDRESS');
  assert.equal(only({ message: 'App hanging for at least 2000 ms.', culprit: event.culprit }), 'App hanging for at least 2000 ms.');
  assert.equal(only({ culprit: event.culprit }), 'LensCore in ProxyServer.start()');
  assert.equal(parseAlert({}).title, 'Sentry issue');
});

test('the rule name falls back to the alert title, and the environment to its tag', () => {
  const parsed = parseAlert({ data: { event: { environment: 'staging' }, issue_alert: { title: 'Crashes' } } });
  assert.equal(parsed.rule, 'Crashes');
  assert.equal(parsed.environment, 'staging');
});

test('only a link into Sentry is kept, and unknown levels get no color of their own', () => {
  const event = (fields) => ({ data: { event: { ...alert.data.event, ...fields } } });
  const parsed = parseAlert(event({ web_url: 'https://example.com/phish', level: 'loud' }));
  assert.equal(parsed.url, null);
  assert.equal(parsed.level, null);
  const embed = discordAlert(parsed).embeds[0];
  assert.equal(embed.url, undefined);
  assert.ok(!embed.fields.some((field) => field.name === 'Level'));
  assert.equal(parseAlert(event({ web_url: 'http://lens-3g.sentry.io/issues/1/' })).url, null);
  assert.equal(parseAlert(event({ web_url: 'https://sentry.io.example.com/' })).url, null);
  assert.equal(parseAlert(event({ web_url: 'https://sentry.io/organizations/lens-3g/issues/1/' })).url,
    'https://sentry.io/organizations/lens-3g/issues/1/');
});

test('long text is clipped to what Discord takes, never keeping half of an emoji', () => {
  const clipped = (event) => discordAlert(parseAlert({ data: { event } })).embeds[0];
  const embed = clipped({ title: 'x'.repeat(500), culprit: 'y'.repeat(5000) });
  assert.equal(embed.title.length, 256);
  assert.equal(embed.description.length, 1000);
  const emoji = clipped({ title: `${'x'.repeat(254)}😀 and more` }).title;
  assert.ok(emoji.isWellFormed());
  assert.equal(emoji, `${'x'.repeat(254)}…`);
});

const issue = {
  shortId: 'LENS-MACOS-1',
  count: '10',
  userCount: 3,
  status: 'unresolved',
  substatus: 'escalating',
  priority: 'high',
  firstSeen: '2026-11-27T11:05:00Z',
  lastSeen: '2026-11-28T01:18:00Z',
  permalink: 'https://lens-3g.sentry.io/issues/6012345678/',
};
const issueURL = 'https://us.sentry.io/api/0/organizations/lens-3g/issues/6012345678/';
const withIssue = { ...alert, data: { ...alert.data, event: { ...alert.data.event, issue_url: issueURL } } };

function network({ details = issue, status = 200 } = {}) {
  const calls = { sentry: [], discord: [] };
  globalThis.fetch = async (url, init) => {
    if (String(url).startsWith('https://us.sentry.io/')) {
      calls.sentry.push({ url, authorization: init.headers.Authorization });
      return new Response(JSON.stringify(details), { status });
    }
    calls.discord.push({ url, body: JSON.parse(init.body) });
    return new Response(null, { status: 204 });
  };
  return calls;
}

test("with the API token the card shows the issue's state and counts, and links to it", async () => {
  const calls = network();
  const response = await handleSentryAlert(post(withIssue), { ...env, SENTRY_API_TOKEN: 'api-token' });
  assert.equal(response.status, 200);
  assert.deepEqual(calls.sentry, [{ url: issueURL, authorization: 'Bearer api-token' }]);
  const [message] = calls.discord.map((call) => call.body);
  const [embed] = message.embeds;
  assert.deepEqual(embed.fields.slice(0, 5).map((field) => [field.name, field.value]), [
    ['Status', 'Escalating'],
    ['Priority', 'High'],
    ['Events', '10'],
    ['Users', '3'],
    ['First seen', `<t:${Date.parse(issue.firstSeen) / 1000}:R>`],
  ]);
  assert.equal(embed.footer.text, 'LENS-MACOS-1');
  assert.equal(embed.timestamp, '2026-11-28T01:18:00.000Z');
  const [open, github] = message.components[0].components;
  assert.deepEqual(open, { type: 2, style: 5, label: 'Open in Sentry', url: issue.permalink });
  const githubURL = new URL(github.url);
  assert.equal(githubURL.origin + githubURL.pathname, 'https://github.com/WhiteHyun/Lens-private/issues/new');
  assert.equal(githubURL.searchParams.get('title'), `[LENS-MACOS-1] ${alert.data.event.title}`);
  assert.equal(githubURL.searchParams.get('body'), `Sentry: ${issue.permalink}`);
});

test('without the token, or for an address outside Sentry, the API is not called', async () => {
  let calls = network();
  await handleSentryAlert(post(withIssue), env);
  assert.equal(calls.sentry.length, 0);
  assert.equal(calls.discord[0].body.embeds[0].fields[0].name, 'Level');

  calls = network();
  const elsewhere = { ...alert, data: { ...alert.data, event: { ...alert.data.event, issue_url: 'https://example.com/api/0/issues/1/' } } };
  await handleSentryAlert(post(elsewhere), { ...env, SENTRY_API_TOKEN: 'api-token' });
  assert.equal(calls.sentry.length, 0);
  assert.equal(parseAlert({ data: { event: { issue_url: 'https://lens-3g.sentry.io/issues/1/' } } }).issueURL, null);
});

test('an issue the API refuses leaves the plain card, and the failure is logged', async () => {
  const calls = network({ status: 403, details: { detail: 'You do not have permission' } });
  const logged = [];
  const original = console.error;
  console.error = (message) => logged.push(message);
  try {
    await handleSentryAlert(post(withIssue), { ...env, SENTRY_API_TOKEN: 'api-token' });
  } finally {
    console.error = original;
  }
  assert.equal(calls.discord.length, 1);
  assert.equal(calls.discord[0].body.embeds[0].footer, undefined);
  assert.deepEqual(logged, ["Sentry didn't return the issue: HTTP 403."]);
});

test("odd issue fields are dropped, and Sentry's link is kept only when it points into Sentry", () => {
  const parsed = parseIssue({ count: 'many', userCount: '3', firstSeen: 'yesterday', permalink: 'https://example.com/' });
  assert.equal(parsed.events, null);
  assert.equal(parsed.users, null);
  assert.equal(parsed.firstSeen, null);
  assert.equal(parsed.permalink, null);
  assert.equal(parseIssue({ count: 7 }).events, 7);
  assert.equal(parseIssue({ status: 'ignored', substatus: 'archived_until_escalating' }).status, 'archived_until_escalating');
  assert.equal(discordAlert(parseAlert({}), parseIssue({ substatus: 'archived_until_escalating' })).embeds[0].fields[0].value,
    'Archived until escalating');
  assert.equal(parseIssue(null), null);
});

test('the GitHub link shortens a long title until it fits a button', () => {
  const long = parseAlert({ data: { event: { title: '앱이 멈췄습니다 '.repeat(40) } } });
  const url = githubIssueURL(long, { shortID: 'LENS-MACOS-9' }, issue.permalink);
  assert.ok(url.length <= 512);
  assert.ok(new URL(url).searchParams.get('title').startsWith('[LENS-MACOS-9] 앱이 멈췄습니다'));
  const message = discordAlert(long, null);
  assert.ok(message.components === undefined || message.components[0].components.every((button) => button.url.length <= 512));
});
