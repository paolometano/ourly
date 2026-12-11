'use strict';

const STREAK_TIME_ZONE = 'Asia/Manila';
const MILESTONES = [3, 7, 14, 30, 50, 100, 365];

const formatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: STREAK_TIME_ZONE,
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

function dayKey(date) {
  const parts = Object.fromEntries(
    formatter.formatToParts(date).filter((part) => part.type !== 'literal')
      .map((part) => [part.type, part.value]),
  );
  return `${parts.year}-${parts.month}-${parts.day}`;
}

function monthKey(date) {
  return dayKey(date).slice(0, 7);
}

function dayNumber(key) {
  const [year, month, day] = key.split('-').map(Number);
  return Math.floor(Date.UTC(year, month - 1, day) / 86400000);
}

function addDays(key, count) {
  const value = new Date((dayNumber(key) + count) * 86400000);
  return value.toISOString().slice(0, 10);
}

function resetMonthlyRestores(state, now) {
  const month = monthKey(now);
  if (state.restoreMonth === month) return state;
  return {...state, restoreMonth: month, restoresRemaining: 5, restoredDates: []};
}

function reachedMilestone(previous, current, celebrated = []) {
  return MILESTONES.find((value) => previous < value && current >= value && !celebrated.includes(value)) || null;
}

function applyCalendarMaintenance(rawState, now) {
  const today = dayKey(now);
  let state = resetMonthlyRestores({...rawState}, now);
  const outcome = {restoreEligible: false, expired: false};
  const expiry = state.pendingRestoreExpiresAt?.toDate?.() || state.pendingRestoreExpiresAt;
  if (state.pendingMissedDate && expiry instanceof Date && now > expiry) {
    state = {...state, currentStreak: 0, lastCompletedDate: null,
      pendingMissedDate: null, pendingRestoreExpiresAt: null};
    outcome.expired = true;
  }
  const last = state.lastCompletedDate;
  if (state.currentStreak > 0 && last && last !== today && !state.pendingMissedDate) {
    const gap = dayNumber(today) - dayNumber(last);
    if (gap === 2) {
      const missed = addDays(last, 1);
      const expiresAt = new Date((dayNumber(missed) + 3) * 86400000 - 8 * 3600000);
      state = {...state, pendingMissedDate: missed, pendingRestoreExpiresAt: expiresAt};
      outcome.restoreEligible = true;
    } else if (gap > 2) {
      state = {...state, currentStreak: 0, lastCompletedDate: null};
    }
  }
  return {state, outcome};
}

function applyInteraction(rawState, {uid, members, now}) {
  const today = dayKey(now);
  let state = {
    currentStreak: 0,
    longestStreak: 0,
    activeDates: {},
    celebratedMilestones: [],
    restoresRemaining: 5,
    restoredDates: [],
    ...rawState,
  };
  const outcome = {waiting: false, completed: false, milestone: null, restoreEligible: false};
  const maintained = applyCalendarMaintenance(state, now);
  state = maintained.state;
  outcome.restoreEligible = maintained.outcome.restoreEligible;
  state.activeDates = {...state.activeDates, [uid]: today};
  if (members.length !== 2 || !members.includes(uid)) return {state, outcome};
  if (state.pendingMissedDate || state.lastCompletedDate === today) return {state, outcome};
  const previous = state.currentStreak;
  const consecutive = state.lastCompletedDate && dayNumber(today) - dayNumber(state.lastCompletedDate) === 1;
  state.currentStreak = consecutive ? previous + 1 : 1;
  state.longestStreak = Math.max(state.longestStreak, state.currentStreak);
  state.lastCompletedDate = today;
  state.streakStartedAt = state.currentStreak === 1 ? now : state.streakStartedAt;
  outcome.completed = true;
  outcome.milestone = reachedMilestone(previous, state.currentStreak, state.celebratedMilestones);
  if (outcome.milestone) {
    state.celebratedMilestones = [...state.celebratedMilestones, outcome.milestone];
    state.latestMilestone = outcome.milestone;
  }
  return {state, outcome};
}

function applyRestore(rawState, {members, now}) {
  let state = resetMonthlyRestores({...rawState}, now);
  const missed = state.pendingMissedDate;
  const expiry = state.pendingRestoreExpiresAt?.toDate?.() || state.pendingRestoreExpiresAt;
  if (!missed) throw new Error('no-pending-restore');
  if (!(expiry instanceof Date) || now > expiry) throw new Error('restore-expired');
  if ((state.restoresRemaining || 0) <= 0) throw new Error('no-restores');
  if ((state.restoredDates || []).includes(missed)) throw new Error('already-restored');
  const today = dayKey(now);
  const previous = state.currentStreak || 0;
  state.restoresRemaining -= 1;
  state.restoredDates = [...(state.restoredDates || []), missed];
  state.lastRestoreAt = now;
  state.lastCompletedDate = missed;
  state.pendingMissedDate = null;
  state.pendingRestoreExpiresAt = null;
  if (members.length === 2 && members.every((member) => state.activeDates?.[member] === today)) {
    state.currentStreak = previous + 1;
    state.longestStreak = Math.max(state.longestStreak || 0, state.currentStreak);
    state.lastCompletedDate = today;
  }
  const milestone = reachedMilestone(previous, state.currentStreak, state.celebratedMilestones || []);
  if (milestone) {
    state.celebratedMilestones = [...(state.celebratedMilestones || []), milestone];
    state.latestMilestone = milestone;
  }
  return {state, milestone};
}

module.exports = {STREAK_TIME_ZONE, MILESTONES, dayKey, monthKey, dayNumber, addDays,
  resetMonthlyRestores, applyCalendarMaintenance, applyInteraction, applyRestore};
