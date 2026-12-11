'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {dayKey, applyCalendarMaintenance, applyInteraction, applyRestore} = require('../streak_policy');

const members = ['alice', 'bob'];
const at = (value) => new Date(value);

test('uses one stable Manila calendar day across device timezones', () => {
  assert.equal(dayKey(at('2026-10-30T15:59:59Z')), '2026-10-30');
  assert.equal(dayKey(at('2026-10-30T16:00:00Z')), '2026-10-31');
});

test('activates immediately when either partner interacts and increments once', () => {
  const first = applyInteraction({}, {uid: 'alice', members, now: at('2026-10-30T04:00:00Z')});
  assert.equal(first.state.currentStreak, 1);
  assert.equal(first.outcome.completed, true);
  const second = applyInteraction(first.state, {uid: 'bob', members, now: at('2026-10-30T05:00:00Z')});
  assert.equal(second.state.currentStreak, 1);
  const duplicate = applyInteraction(second.state, {uid: 'alice', members, now: at('2026-10-30T06:00:00Z')});
  assert.equal(duplicate.state.currentStreak, 1);
});

test('partner activity uses the same policy for every supported content kind', () => {
  for (const kind of ['messages', 'notes', 'plans', 'memories']) {
    const result = applyInteraction({}, {uid: 'bob', members, now: at('2026-10-30T05:00:00Z')});
    assert.equal(result.state.currentStreak, 1, kind);
    assert.equal(result.state.activeDates.bob, '2026-10-30', kind);
  }
});

test('creates a restore window for exactly one missed day', () => {
  const result = applyInteraction({currentStreak: 24, longestStreak: 24,
    lastCompletedDate: '2026-10-28', activeDates: {}, restoreMonth: '2026-10',
    restoresRemaining: 5}, {uid: 'alice', members, now: at('2026-10-30T04:00:00Z')});
  assert.equal(result.state.pendingMissedDate, '2026-10-29');
  assert.equal(result.state.currentStreak, 24);
});

test('calendar maintenance creates a restore offer without an interaction', () => {
  const result = applyCalendarMaintenance({currentStreak: 12, longestStreak: 12,
    lastCompletedDate: '2026-10-28', restoreMonth: '2026-10', restoresRemaining: 5},
  at('2026-10-29T16:05:00Z'));
  assert.equal(result.state.pendingMissedDate, '2026-10-29');
  assert.equal(result.outcome.restoreEligible, true);
});

test('restore is atomic-state compatible and cannot be reused', () => {
  const state = {currentStreak: 24, longestStreak: 24, pendingMissedDate: '2026-10-29',
    pendingRestoreExpiresAt: at('2026-11-01T16:00:00Z'), restoresRemaining: 5,
    restoreMonth: '2026-10', restoredDates: [], activeDates: {}};
  const restored = applyRestore(state, {members, now: at('2026-10-30T05:00:00Z')});
  assert.equal(restored.state.currentStreak, 24);
  assert.equal(restored.state.restoresRemaining, 4);
  assert.throws(() => applyRestore(restored.state, {members, now: at('2026-10-30T06:00:00Z')}), /no-pending-restore/);
});

test('restore rejects expired windows and exhausted allowances', () => {
  const base = {currentStreak: 10, longestStreak: 10, pendingMissedDate: '2026-10-29',
    restoreMonth: '2026-10', restoredDates: [], activeDates: {}};
  assert.throws(() => applyRestore({...base, restoresRemaining: 5,
    pendingRestoreExpiresAt: at('2026-10-30T04:00:00Z')},
  {members, now: at('2026-10-30T05:00:00Z')}), /restore-expired/);
  assert.throws(() => applyRestore({...base, restoresRemaining: 0,
    pendingRestoreExpiresAt: at('2026-11-01T04:00:00Z')},
  {members, now: at('2026-10-30T05:00:00Z')}), /no-restores/);
});

test('monthly allowance resets without resetting the streak', () => {
  const result = applyInteraction({currentStreak: 7, longestStreak: 7,
    lastCompletedDate: '2026-10-31', restoreMonth: '2026-10', restoresRemaining: 0,
    activeDates: {alice: '2026-11-01'}}, {uid: 'bob', members, now: at('2026-10-31T18:00:00Z')});
  assert.equal(result.state.restoresRemaining, 5);
  assert.equal(result.state.restoreMonth, '2026-11');
  assert.equal(result.state.currentStreak, 8);
});
