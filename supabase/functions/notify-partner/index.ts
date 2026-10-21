// Edge Function: notify-partner
// Triggered by a Supabase Database Webhook on INSERT into public.ourly_notifications.
// Sends one generic Firebase Cloud Messaging (FCM) push per registered device of the
// recipient. It never reads or decrypts chat/note content: texts are fixed strings.
// Auth: shared secret in the `x-ourly-hook-secret` header (verify_jwt is disabled).
// Secrets required: FCM_SERVICE_ACCOUNT_JSON, OURLY_PUSH_WEBHOOK_SECRET.
import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import { importPKCS8, SignJWT } from 'npm:jose@6.1.0';

const texts: Record<string, string> = {
  messages: 'You have a new encrypted message.',
  notes: 'Your partner added a love note.',
  plans: 'Your partner added a plan.',
  memories: 'Your partner saved a memory.',
};
/** Compares two strings in constant time so the secret cannot be guessed by timing. */
function safeEqual(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

let oauth: { token: string; expires: number } | undefined;

/** Returns a cached Google OAuth access token for the FCM scope, refreshing when near expiry. */
async function googleToken(account: { client_email: string; private_key: string }) {
  if (oauth && oauth.expires > Date.now()) return oauth.token;
  const key = await importPKCS8(account.private_key, 'RS256');
  const assertion = await new SignJWT({ scope: 'https://www.googleapis.com/auth/firebase.messaging' })
    .setProtectedHeader({ alg: 'RS256' }).setIssuer(account.client_email)
    .setAudience('https://oauth2.googleapis.com/token').setIssuedAt().setExpirationTime('1h').sign(key);
  const response = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error('OAuth request failed');
  const data = await response.json();
  oauth = { token: data.access_token, expires: Date.now() + (Number(data.expires_in) - 120) * 1000 };
  return oauth.token;
}

Deno.serve(async (request) => {
  const respond = (status: number, body: object) => new Response(JSON.stringify(body), {
    status, headers: { 'Content-Type': 'application/json' },
  });
  if (request.method !== 'POST') return respond(405, { error: 'POST required' });
  const secret = Deno.env.get('OURLY_PUSH_WEBHOOK_SECRET');
  if (!secret || !safeEqual(request.headers.get('x-ourly-hook-secret') ?? '', secret)) return respond(401, { error: 'Unauthorized' });
  try {
    const payload = await request.json();
    const id = payload.record?.id;
    if (payload.type !== 'INSERT' || payload.table !== 'ourly_notifications' ||
        payload.schema !== 'public' || typeof id !== 'string' || !/^[0-9a-f-]{36}$/i.test(id)) {
      return respond(400, { error: 'Invalid event' });
    }
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    // Use the database record, never caller-supplied recipients or message text.
    const { data: event, error } = await db.from('ourly_notifications').select('*').eq('id', id).maybeSingle();
    if (error) throw error;
    if (!event || event.pushed_at || event.read_at) return respond(200, { skipped: true });
    const { data: members, error: memberError } = await db.from('couple_members').select('user_id').eq('couple_id', event.couple_id);
    if (memberError) throw memberError;
    if (!members?.some((r) => r.user_id === event.recipient_id) ||
        !members.some((r) => r.user_id === event.actor_id)) return respond(200, { skipped: true });
    const { data: tokens, error: tokenError } = await db.from('ourly_push_tokens').select('token').eq('user_id', event.recipient_id).limit(20);
    if (tokenError) throw tokenError;
    if (!tokens?.length) return respond(200, { registered_devices: 0 });
    const account = JSON.parse(Deno.env.get('FCM_SERVICE_ACCOUNT_JSON') ?? '{}');
    if (!account.project_id || !account.client_email || !account.private_key) throw new Error('Missing Firebase server configuration');
    const accessToken = await googleToken(account);
    let failed = 0;
    for (const { token } of tokens) {
      const { data: delivered, error: deliveryError } = await db.from('ourly_push_deliveries').select('notification_id')
        .eq('notification_id', id).eq('token', token).maybeSingle();
      if (deliveryError) throw deliveryError;
      if (delivered) continue;
      const response = await fetch(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.project_id)}/messages:send`, {
        method: 'POST', signal: AbortSignal.timeout(15000),
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ message: {
          token,
          notification: { title: 'Ourly', body: texts[event.kind] ?? 'Your partner shared an update.' },
          data: { notification_id: id, kind: event.kind, couple_id: event.couple_id, recipient_id: event.recipient_id },
          android: { priority: 'high', ttl: '86400s', notification: {
            channel_id: 'ourly_partner', icon: 'ic_stat_ourly', tag: id, sound: 'default', visibility: 'PRIVATE',
          } },
        } }),
      });
      if (response.ok) {
        const { error: recordError } = await db.from('ourly_push_deliveries').upsert({ notification_id: id, token });
        if (recordError) throw recordError;
      } else {
        // A non-JSON error body must not abort the remaining devices.
        const body = await response.json().catch(() => ({}));
        const unregistered = body.error?.details?.some((d: { errorCode?: string }) => d.errorCode === 'UNREGISTERED');
        if (unregistered) {
          const { error: removeError } = await db.from('ourly_push_tokens').delete().eq('token', token);
          if (removeError) throw removeError;
        } else { failed++; }
      }
    }
    if (failed) return respond(502, { error: 'Some deliveries failed. Retry this event.' });
    const { error: doneError } = await db.from('ourly_notifications').update({ pushed_at: new Date().toISOString() }).eq('id', id);
    if (doneError) throw doneError;
    return respond(200, { delivered: true });
  } catch (_) {
    // Avoid logging tokens, keys, account IDs, or encrypted message envelopes.
    return respond(500, { error: 'Push delivery failed. Check server configuration and retry the event.' });
  }
});
