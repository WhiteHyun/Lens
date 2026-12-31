export const KINDS = {
  bug: { title: 'Bug report', color: 0xe5484d },
  idea: { title: 'Idea', color: 0x3e63dd },
  question: { title: 'Question', color: 0x8e8c99 },
};

// Discord: an embed description holds 4096 characters.
export const MAX_TEXT = 4000;
const MAX_BODY_BYTES = 16 * 1024;
const VERSION_PATTERN = /^[\w.\-() ]{1,40}$/;
const EMAIL_PATTERN = /^[^\s@<>]{1,64}@[^\s@<>]{1,190}\.[A-Za-z]{2,}$/;

export async function handleFeedback(request, env) {
  if (request.method !== 'POST') {
    return json({ error: 'Use POST.' }, 405, { Allow: 'POST' });
  }
  if (env.FEEDBACK_LIMITER) {
    const key = request.headers.get('CF-Connecting-IP') ?? 'unknown';
    const { success } = await env.FEEDBACK_LIMITER.limit({ key });
    if (!success) return json({ error: 'Too many messages. Try again in a minute.' }, 429);
  }
  if (!env.DISCORD_FEEDBACK_WEBHOOK) {
    return json({ error: 'Feedback is not set up yet.' }, 503);
  }
  const raw = await request.text();
  if (new TextEncoder().encode(raw).length > MAX_BODY_BYTES) {
    return json({ error: 'The message is too long.' }, 413);
  }
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return json({ error: 'The message is not JSON.' }, 400);
  }
  const parsed = parseFeedback(body);
  if (parsed.error) return json({ error: parsed.error }, 400);

  const delivered = await fetch(env.DISCORD_FEEDBACK_WEBHOOK, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(discordMessage(parsed.value)),
  });
  if (!delivered.ok) return json({ error: "The message couldn't be delivered. Try again later." }, 502);
  return json({ ok: true }, 200);
}

export function parseFeedback(body) {
  if (typeof body !== 'object' || body === null) return { error: 'The message is empty.' };
  const kind = body.kind;
  if (!Object.hasOwn(KINDS, kind)) return { error: 'Unknown kind.' };
  const text = typeof body.text === 'string' ? body.text.trim() : '';
  if (!text) return { error: 'Write a message first.' };
  if (text.length > MAX_TEXT) return { error: `Keep the message under ${MAX_TEXT} characters.` };
  let email = null;
  if (body.email != null && body.email !== '') {
    if (typeof body.email !== 'string' || !EMAIL_PATTERN.test(body.email.trim())) {
      return { error: "The reply address doesn't look like an email address." };
    }
    email = body.email.trim();
  }
  const version = (value) => (typeof value === 'string' && VERSION_PATTERN.test(value) ? value : 'unknown');
  return {
    value: {
      kind,
      text,
      email,
      appVersion: version(body.appVersion),
      osVersion: version(body.osVersion),
      arch: version(body.arch),
    },
  };
}

export function discordMessage(feedback) {
  const kind = KINDS[feedback.kind];
  return {
    username: 'Lens Feedback',
    allowed_mentions: { parse: [] },
    embeds: [
      {
        title: kind.title,
        description: feedback.text,
        color: kind.color,
        fields: [
          { name: 'Reply to', value: feedback.email ?? '—', inline: true },
          { name: 'Lens', value: feedback.appVersion, inline: true },
          { name: 'macOS', value: `${feedback.osVersion} (${feedback.arch})`, inline: true },
        ],
      },
    ],
  };
}

function json(value, status, headers = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers },
  });
}
