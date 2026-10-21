'use strict';

function preferenceFor(kind, data = {}) {
  if (kind === 'messages') return 'New Messages';
  if (kind === 'plans') return data.category === 'Class' ? 'Class Reminders' : 'Plan Reminders';
  if (kind === 'notes') return 'Note Alerts';
  if (kind === 'memories') return 'Shared Memories';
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
  const title = reminder ? 'A little reminder 💗' : ({plans: 'A new plan together 💗', notes: 'A note for you 💌', memories: 'A new memory together 💕'}[kind] || 'Ourly update');
  return {title, body: String(data.title || 'Open Ourly to see what’s new.').slice(0, 160)};
}

module.exports = {preferenceFor, notificationFor};
