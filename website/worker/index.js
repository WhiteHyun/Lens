import { handleFeedback } from './feedback.js';
import { handleSentryAlert } from './sentry-alert.js';

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname === '/api/feedback') return handleFeedback(request, env);
    if (url.pathname === '/api/sentry-alert') return handleSentryAlert(request, env, ctx);
    if (url.pathname.startsWith('/api/')) {
      return new Response(JSON.stringify({ error: 'Not found.' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    return env.ASSETS.fetch(request);
  },
};
