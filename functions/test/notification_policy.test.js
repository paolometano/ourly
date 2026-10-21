const {test} = require('node:test');
const assert = require('node:assert/strict');
const {preferenceFor, notificationFor} = require('../notification_policy');

test('each content type uses its own preference', () => {
  assert.equal(preferenceFor('messages'), 'New Messages');
  assert.equal(preferenceFor('plans', {category: 'Class'}), 'Class Reminders');
  assert.equal(preferenceFor('plans', {category: 'Personal'}), 'Plan Reminders');
  assert.equal(preferenceFor('notes'), 'Note Alerts');
  assert.equal(preferenceFor('memories'), 'Shared Memories');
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
