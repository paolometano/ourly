const {test} = require('node:test');
const assert = require('node:assert/strict');
const {
  preferenceFor,
  notificationFor,
  notificationIdFor,
  claimNotificationDelivery,
  buildFcmMessage,
} = require('../notification_policy');

test('each content type uses its own preference', () => {
  assert.equal(preferenceFor('messages'), 'New Messages');
  assert.equal(preferenceFor('plans', {category: 'Class'}), 'Class Reminders');
  assert.equal(preferenceFor('plans', {category: 'Personal'}), 'Plan Reminders');
  assert.equal(preferenceFor('notes'), 'Note Alerts');
  assert.equal(preferenceFor('memories'), 'Shared Memories');
  assert.equal(preferenceFor('departure'), 'Home Departure Alerts');
  assert.equal(preferenceFor('streak'), 'Streak Alerts');
});
test('streak notifications use bounded server-provided copy', () => {
  assert.deepEqual(notificationFor('streak', {title: 'Keep it going', body: 'Today'}), {
    title: 'Keep it going', body: 'Today',
  });
  assert.equal(notificationFor('streak', {}, {'Streak Alerts': false}), null);
});
test('departure notifications use the exact partner alert text', () => {
  assert.deepEqual(notificationFor('departure', {}), {
    title: 'Home departure alert',
    body: 'Your partner has left home.',
  });
  assert.equal(notificationFor('departure', {}, {'Home Departure Alerts': false}), null);
});
test('disabled categories do not send notifications', () => {
  assert.equal(notificationFor('messages', {text: 'private'}, {'New Messages': false}), null);
  assert.equal(notificationFor('plans', {category: 'Class'}, {'Class Reminders': false}), null);
  assert.equal(notificationFor('notes', {}, {'Note Alerts': false}), null);
});
test('message previews never leak text when switched off', () => {
  const result = notificationFor('messages', {text: 'private detail'}, {'Message Previews': false});
  assert(!JSON.stringify(result).includes('private detail'));
});
test('media messages and reminders have usable, bounded descriptions', () => {
  assert.equal(notificationFor('messages', {type: 'audio'}).body, 'Voice note');
  assert.equal(notificationFor('messages', {text: 'a'.repeat(5000)}).body.length, 160);
  assert.equal(notificationFor('plans', {title: 'Dinner'}, {}, true).title, 'A little reminder 💗');
});

test('notification IDs are deterministic and use the full event input', () => {
  assert.equal(notificationIdFor('couple/messages/one'), notificationIdFor('couple/messages/one'));
  assert.notEqual(notificationIdFor('couple/messages/one'), notificationIdFor('couple/messages/two'));
  assert.equal(notificationIdFor('couple/messages/one').length, 64);
});

test('delivery claims are exclusive until their lease expires', async () => {
  let record;
  const transaction = {
    async get() {
      return {
        exists: record !== undefined,
        get: (key) => record?.[key],
      };
    },
    create(_ref, value) {
      record = value;
    },
    update(_ref, value) {
      record = {...record, ...value};
    },
  };
  const ref = {};
  const payload = {title: 'Partner', body: 'Hello'};
  assert.equal(await claimNotificationDelivery(transaction, ref, payload, 1000), true);
  assert.equal(record.deliveryState, 'sending');
  assert.equal(await claimNotificationDelivery(transaction, ref, payload, 2000), false);
  assert.equal(await claimNotificationDelivery(transaction, ref, payload, 123001), true);
  record.deliveryState = 'sent';
  assert.equal(await claimNotificationDelivery(transaction, ref, payload, 300000), false);
});

test('FCM payload supports OS display and stable duplicate collapse', () => {
  const message = buildFcmMessage(['token'], {title: 'Partner', body: 'Hello'}, {
    coupleId: 'couple',
    eventId: 'couple/messages/one',
    notificationId: notificationIdFor('couple/messages/one'),
    recipientUid: 'bob',
    senderUid: 'alice',
    type: 'messages',
  });
  assert.deepEqual(message.notification, {title: 'Partner', body: 'Hello'});
  assert.equal(message.data.eventId, 'couple/messages/one');
  assert.equal(message.android.notification.channelId, 'ourly_partner');
  assert.equal(message.android.notification.tag, message.data.notificationId);
  assert.equal(message.apns.headers['apns-collapse-id'], message.data.notificationId);
  assert.deepEqual(message.tokens, ['token']);
});
