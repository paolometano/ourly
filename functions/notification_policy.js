'use strict';
const {createHash} = require('node:crypto');

function preferenceFor(kind, data = {}) {
  if (kind === 'messages') return 'New Messages';
  if (kind === 'plans') return data.category === 'Class' ? 'Class Reminders' : 'Plan Reminders';
  if (kind === 'notes') return 'Note Alerts';
  if (kind === 'memories') return 'Shared Memories';
  if (kind === 'departure') return 'Home Departure Alerts';
  if (kind === 'streak') return 'Streak Alerts';
  return 'App Updates';
}

function notificationFor(kind, data, preferences = {}, reminder = false) {
  if (preferences[preferenceFor(kind, data)] === false) return null;
  if (kind === 'messages') {
    const preview = preferences['Message Previews'] !== false;
    return { title: 'Your love sent a message 💕', body: preview
      ? String(data.text || ({image: 'Photo', video: 'Video', audio: 'Voice note'}[data.type]) || 'New message').slice(0, 160)
      : 'Open Ourly to read your partner’s message.' };
  }
  if (kind === 'departure') {
    return {title: 'Home departure alert', body: 'Your partner has left home.'};
  }
  if (kind === 'streak') {
    return {
      title: String(data.title || 'Your streak is waiting for you 🔥').slice(0, 120),
      body: String(data.body || 'Open Ourly to keep it going.').slice(0, 160),
    };
  }
  const title = reminder ? 'A little reminder 💗' : ({plans: 'A new plan together 💗', notes: 'A note for you 💌', memories: 'A new memory together 💕'}[kind] || 'Ourly update');
  return {title, body: String(data.title || 'Open Ourly to see what’s new.').slice(0, 160)};
}

function notificationIdFor(eventId) {
  return createHash('sha256').update(String(eventId)).digest('hex');
}

async function claimNotificationDelivery(
  transaction,
  ref,
  record,
  now = Date.now(),
  leaseDuration = 120000,
) {
  const existing = await transaction.get(ref);
  const leaseUntil = new Date(now + leaseDuration);
  if (!existing.exists) {
    transaction.create(ref, {
      ...record,
      deliveryState: 'sending',
      deliveryLeaseUntil: leaseUntil,
    });
    return true;
  }
  const state = existing.get('deliveryState');
  if (state === 'sent' || state === 'skipped') return false;
  const currentLease = existing.get('deliveryLeaseUntil');
  const leaseMillis = currentLease instanceof Date
    ? currentLease.getTime()
    : currentLease?.toMillis?.() || 0;
  if (leaseMillis > now) return false;
  transaction.update(ref, {
    deliveryState: 'sending',
    deliveryLeaseUntil: leaseUntil,
  });
  return true;
}

function buildFcmMessage(tokens, payload, {
  category = '',
  coupleId,
  eventId,
  notificationId,
  recipientUid,
  senderUid = '',
  type,
}) {
  const safePayload = {
    title: String(payload.title || 'Ourly'),
    body: String(payload.body || 'You have a new update'),
  };
  return {
    tokens,
    notification: safePayload,
    data: {
      ...safePayload,
      type: String(type),
      category: String(category),
      recipientUid: String(recipientUid),
      senderUid: String(senderUid),
      coupleId: String(coupleId),
      eventId: String(eventId),
      notificationId: String(notificationId),
    },
    android: {
      priority: 'high',
      notification: {
        channelId: 'ourly_partner',
        tag: String(notificationId),
        icon: 'ic_notification',
        clickAction: 'FLUTTER_NOTIFICATION_CLICK',
      },
    },
    apns: {
      headers: {
        'apns-priority': '10',
        'apns-collapse-id': String(notificationId).slice(0, 64),
      },
      payload: {
        aps: {
          alert: safePayload,
          sound: 'default',
        },
      },
    },
  };
}

module.exports = {
  preferenceFor,
  notificationFor,
  notificationIdFor,
  claimNotificationDelivery,
  buildFcmMessage,
};
