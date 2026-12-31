export const GITHUB_REPO = 'WhiteHyun/Lens-private';

export const LEVELS = {
  fatal: 0xb4232c,
  error: 0xe5484d,
  warning: 0xf5a524,
  info: 0x3e63dd,
  debug: 0x8e8c99,
};

const MAX_BODY_BYTES = 1024 * 1024;
const MAX_TITLE = 256;
const MAX_DESCRIPTION = 1000;
const MAX_FIELD = 200;
const MAX_RETRY_WAIT_MS = 5000;
const ISSUE_TIMEOUT_MS = 3000;
// Discord: the limit for a link button's URL.
const MAX_BUTTON_URL = 512;

export async function handleSentryAlert(request, env, ctx) {
  if (request.method !== 'POST') {
    return json({ error: 'Use POST.' }, 405, { Allow: 'POST' });
  }
  if (!env.SENTRY_CLIENT_SECRET || !env.DISCORD_ALERTS_WEBHOOK) {
    return json({ error: 'Alerts are not set up yet.' }, 503);
  }
  if (Number(request.headers.get('Content-Length') ?? 0) > MAX_BODY_BYTES) {
    return json({ error: 'The alert is too large.' }, 413);
  }
  const raw = await readBody(request, MAX_BODY_BYTES);
  if (raw === null) return json({ error: 'The alert is too large.' }, 413);
  const signature = request.headers.get('Sentry-Hook-Signature');
  if (!(await signedBySentry(raw, signature, env.SENTRY_CLIENT_SECRET))) {
    return json({ error: 'Unknown signature.' }, 401);
  }
  // Sentry: also sends the integration's own installation events.
  if (request.headers.get('Sentry-Hook-Resource') !== 'event_alert') return json({ ok: true }, 200);

  let body;
  try {
    body = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    return json({ error: 'The alert is not JSON.' }, 400);
  }
  if (!isObject(body)) return json({ error: 'The alert is empty.' }, 400);

  // Sentry: counts an answer after a second as a timeout.
  const delivery = relay(parseAlert(body), env);
  if (ctx?.waitUntil) ctx.waitUntil(delivery);
  else await delivery;
  return json({ ok: true }, 200);
}

async function relay(alert, env) {
  const issue = env.SENTRY_API_TOKEN && alert.issueURL ? await fetchIssue(alert.issueURL, env.SENTRY_API_TOKEN) : null;
  const message = discordAlert(alert, issue);
  const status = await send(env.DISCORD_ALERTS_WEBHOOK, JSON.stringify(message));
  if (status >= 200 && status < 300) return true;
  if (status !== 400 || !message.components) return false;
  const { components, ...plain } = message;
  return deliver(env.DISCORD_ALERTS_WEBHOOK, JSON.stringify(plain));
}

export async function fetchIssue(url, token) {
  try {
    const response = await fetch(url, {
      headers: { Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(ISSUE_TIMEOUT_MS),
    });
    if (!response.ok) {
      console.error(`Sentry didn't return the issue: HTTP ${response.status}.`);
      return null;
    }
    return parseIssue(await response.json());
  } catch (error) {
    console.error(`Sentry couldn't be reached for the issue: ${error?.name ?? 'Error'}.`);
    return null;
  }
}

export function parseIssue(body) {
  if (!isObject(body)) return null;
  const events = Number.parseInt(typeof body.count === 'number' ? String(body.count) : text(body.count), 10);
  return {
    shortID: text(body.shortId),
    events: Number.isFinite(events) ? events : null,
    users: Number.isInteger(body.userCount) ? body.userCount : null,
    status: text(body.substatus) || text(body.status),
    priority: text(body.priority),
    firstSeen: unixSeconds(body.firstSeen),
    lastSeen: unixSeconds(body.lastSeen),
    permalink: sentryURL(body.permalink),
  };
}

export function parseAlert(body) {
  const data = isObject(body.data) ? body.data : {};
  const event = isObject(data.event) ? data.event : {};
  const metadata = isObject(event.metadata) ? event.metadata : {};
  const exception = [text(metadata.type), text(metadata.value)].filter(Boolean).join(': ');
  const level = text(event.level);
  const issueAlert = isObject(data.issue_alert) ? data.issue_alert : {};
  return {
    title: text(event.title) || exception || text(event.message) || text(event.culprit) || 'Sentry issue',
    culprit: text(event.culprit),
    url: sentryURL(event.web_url),
    issueURL: sentryAPIURL(event.issue_url),
    level: Object.hasOwn(LEVELS, level) ? level : null,
    release: text(event.release),
    environment: text(event.environment) || tag(event.tags, 'environment'),
    process: tag(event.tags, 'process'),
    rule: text(data.triggered_rule) || text(issueAlert.title),
  };
}

export function discordAlert(alert, issue = null) {
  const fields = [
    ['Status', titleCase(issue?.status)],
    ['Priority', titleCase(issue?.priority)],
    ['Events', issue?.events?.toString()],
    ['Users', issue?.users?.toString()],
    ['First seen', issue?.firstSeen ? `<t:${issue.firstSeen}:R>` : null],
    ['Level', alert.level],
    ['Release', alert.release],
    ['Environment', alert.environment],
    ['Process', alert.process],
    ['Rule', alert.rule],
  ]
    .filter(([, value]) => value)
    .map(([name, value]) => ({ name, value: clip(value, MAX_FIELD), inline: true }));
  const embed = {
    title: clip(alert.title, MAX_TITLE),
    color: LEVELS[alert.level] ?? LEVELS.debug,
    fields,
  };
  if (alert.culprit) embed.description = clip(alert.culprit, MAX_DESCRIPTION);
  if (alert.url) embed.url = alert.url;
  if (issue?.shortID) embed.footer = { text: issue.shortID };
  if (issue?.lastSeen) embed.timestamp = new Date(issue.lastSeen * 1000).toISOString();

  const message = {
    username: 'Lens Alerts',
    allowed_mentions: { parse: [] },
    embeds: [embed],
  };
  const sentryLink = issue?.permalink ?? alert.url;
  const buttons = [
    ['Open in Sentry', sentryLink],
    ['New GitHub issue', githubIssueURL(alert, issue, sentryLink)],
  ]
    .filter(([, url]) => url && url.length <= MAX_BUTTON_URL)
    .map(([label, url]) => ({ type: 2, style: 5, label, url }));
  if (buttons.length) message.components = [{ type: 1, components: buttons }];
  return message;
}

export function githubIssueURL(alert, issue, sentryLink) {
  const prefix = issue?.shortID ? `[${issue.shortID}] ` : '';
  for (let length = 120; length >= 20; length -= 20) {
    const url = new URL(`https://github.com/${GITHUB_REPO}/issues/new`);
    url.searchParams.set('title', `${prefix}${clip(alert.title, length)}`);
    if (sentryLink) url.searchParams.set('body', `Sentry: ${sentryLink}`);
    if (url.href.length <= MAX_BUTTON_URL) return url.href;
  }
  return null;
}

/* Discord: takes about 5 messages in 2 seconds, and Sentry doesn't resend. */
export async function deliver(webhook, message) {
  const status = await send(webhook, message);
  return status >= 200 && status < 300;
}

async function send(webhook, message) {
  try {
    let response = await post(webhook, message);
    if (response.status === 429) {
      const wait = await retryAfter(response);
      if (wait !== null) {
        await new Promise((resolve) => setTimeout(resolve, wait));
        response = await post(webhook, message);
      }
    }
    if (!response.ok) console.error(`Discord didn't take the Sentry alert: HTTP ${response.status}.`);
    return response.status;
  } catch (error) {
    console.error(`Discord couldn't be reached for the Sentry alert: ${error?.name ?? 'Error'}.`);
    return 0;
  }
}

async function readBody(request, limit) {
  if (!request.body) return new Uint8Array();
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const raw = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    raw.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return raw;
}

function post(webhook, message) {
  const url = new URL(webhook);
  // Discord: lets a webhook that no app owns send link buttons.
  url.searchParams.set('with_components', 'true');
  return fetch(url.href, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: message });
}

async function retryAfter(response) {
  let seconds = Number.parseFloat(response.headers.get('Retry-After') ?? '');
  if (!Number.isFinite(seconds)) {
    try {
      seconds = Number((await response.json()).retry_after);
    } catch {
      return null;
    }
  }
  if (!Number.isFinite(seconds) || seconds < 0 || seconds * 1000 > MAX_RETRY_WAIT_MS) return null;
  return Math.ceil(seconds * 1000);
}

async function signedBySentry(raw, signature, secret) {
  if (typeof signature !== 'string' || !/^[0-9a-f]{64}$/i.test(signature)) return false;
  const digest = new Uint8Array(32);
  for (let index = 0; index < 32; index += 1) {
    digest[index] = Number.parseInt(signature.slice(index * 2, index * 2 + 2), 16);
  }
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['verify'],
  );
  return crypto.subtle.verify('HMAC', key, digest, raw);
}

function sentryURL(value) {
  if (typeof value !== 'string') return null;
  try {
    const url = new URL(value);
    const host = url.hostname;
    return url.protocol === 'https:' && (host === 'sentry.io' || host.endsWith('.sentry.io')) ? url.href : null;
  } catch {
    return null;
  }
}

function sentryAPIURL(value) {
  const url = sentryURL(value);
  return url && new URL(url).pathname.startsWith('/api/0/') ? url : null;
}

function unixSeconds(value) {
  const milliseconds = Date.parse(text(value));
  return Number.isFinite(milliseconds) ? Math.floor(milliseconds / 1000) : null;
}

function titleCase(value) {
  if (!value) return null;
  const words = value.replaceAll('_', ' ');
  return words.charAt(0).toUpperCase() + words.slice(1);
}

function tag(tags, key) {
  if (!Array.isArray(tags)) return '';
  const pair = tags.find((entry) => Array.isArray(entry) && entry[0] === key);
  return pair ? text(pair[1]) : '';
}

function text(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function isObject(value) {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function clip(value, limit) {
  if (value.length <= limit) return value;
  let end = limit - 1;
  const last = value.charCodeAt(end - 1);
  if (last >= 0xd800 && last <= 0xdbff) end -= 1;
  return `${value.slice(0, end)}…`;
}

function json(value, status, headers = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers },
  });
}
