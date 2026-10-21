'use strict';
const {randomBytes} = require('node:crypto');
const {initializeApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, FieldValue, Timestamp} = require('firebase-admin/firestore');
const {getMessaging} = require('firebase-admin/messaging');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {onDocumentCreated} = require('firebase-functions/v2/firestore');
const {onSchedule} = require('firebase-functions/v2/scheduler');
const {notificationFor} = require('./notification_policy');
initializeApp();
const db = getFirestore();
const region = 'asia-southeast1';

// Invite knowledge is checked on the server so non-members never need access
// to a couple document containing the current invitation code or member IDs.
exports.joinOurlyCouple = onCall({region, maxInstances: 3}, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in before joining a space.');
  const code = String(request.data?.code || '').trim().toUpperCase();
  if (!/^[A-Z0-9]{8}$/.test(code)) throw new HttpsError('invalid-argument', 'Enter the eight-character invitation code.');
  const uid = request.auth.uid;
  await db.runTransaction(async (tx) => {
    const inviteRef = db.doc(`invites/${code}`);
    const userRef = db.doc(`users/${uid}`);
    const invite = await tx.get(inviteRef);
    const user = await tx.get(userRef);
    if (!invite.exists || typeof invite.get('coupleId') !== 'string') throw new HttpsError('not-found', 'This invitation is unavailable.');
    const coupleRef = db.doc(`couples/${invite.get('coupleId')}`);
    const couple = await tx.get(coupleRef);
    const members = couple.get('memberIds') || [];
    if (user.get('coupleId') || !couple.exists || members.length !== 1 || members.includes(uid) || couple.get('inviteCode') !== code) {
      throw new HttpsError('failed-precondition', 'This invitation is no longer available or your account is already paired.');
    }
    tx.update(coupleRef, {memberIds: [...members, uid]});
    tx.set(userRef, {coupleId: couple.id}, {merge: true});
    tx.delete(inviteRef);
  });
  return {joined: true};
});

async function notifyMembers(cid, kind, data, {reminder = false, eventId = ''} = {}) {
  const couple = await db.doc(`couples/${cid}`).get();
  const members = couple.get('memberIds') || [];
  const actor = data.senderId || data.authorId;
  for (const uid of members) {
    if (!reminder && uid === actor) continue;
    const ref = db.doc(`users/${uid}`);
    const user = await ref.get();
    if (!user.exists) continue;
    const payload = notificationFor(kind, data, user.get('notificationPreferences') || {}, reminder);
    const tokens = [...new Set((user.get('fcmTokens') || []).filter((token) => typeof token === 'string'))].slice(0, 500);
    if (!payload || !tokens.length) continue;
    // Data-only delivery lets the client enforce privacy and current-account checks
    // in both foreground and background instead of letting the OS display raw text.
    const response = await getMessaging().sendEachForMulticast({
      tokens,
      data: {...payload, type: kind, category: String(data.category || ''), recipientUid: uid, eventId},
      android: {priority: 'high'},
      apns: {headers: {'apns-priority': '5'}, payload: {aps: {contentAvailable: true}}},
    });
    const invalid = tokens.filter((_, index) => ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']
      .includes(response.responses[index].error?.code));
    if (invalid.length) await ref.update({fcmTokens: FieldValue.arrayRemove(...invalid)});
    const temporaryFailure = response.responses.find((item) => item.error &&
      !['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(item.error.code));
    if (temporaryFailure) throw temporaryFailure.error;
  }
}

exports.notifyPartner = onDocumentCreated({
  document: 'couples/{cid}/{kind}/{id}', region, retry: true, maxInstances: 3,
}, async (event) => {
  const {cid, kind} = event.params;
  if (!['messages', 'plans', 'notes', 'memories'].includes(kind) || !event.data) return;
  await notifyMembers(cid, kind, event.data.data(), {eventId: `${cid}/${kind}/${event.params.id}`});
});

exports.sendPlanReminders = onSchedule({schedule: '* * * * *', region, timeZone: 'Asia/Manila', maxInstances: 1}, async () => {
  const now = Timestamp.now();
  const due = await db.collectionGroup('plans').where('remindAt', '<=', now).limit(100).get();
  for (const plan of due.docs) {
    const data = plan.data();
    const cid = plan.ref.parent.parent?.id;
    if (!cid || !data.remindAt) continue;
    // Expired reminders are cleared instead of notifying hours or days late.
    if (now.toMillis() - data.remindAt.toMillis() <= 60 * 60 * 1000) {
      await notifyMembers(cid, 'plans', data, {reminder: true, eventId: `reminder-${plan.id}-${data.remindAt.toMillis()}`});
    }
    // A concurrent edit must not lose the reminder for its new time.
    await db.runTransaction(async (tx) => {
      const latest = await tx.get(plan.ref);
      if (latest.exists && latest.get('remindAt')?.isEqual(data.remindAt)) tx.update(plan.ref, {remindAt: FieldValue.delete()});
    });
  }
});

// Only a recently reauthenticated owner can request deletion. All affected
// paths come from the owner's private profile, never from request parameters.
exports.deleteOurlyAccount = onCall({region, timeoutSeconds: 180, maxInstances: 3}, async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in before deleting your account.');
  if (request.data?.confirmation !== 'DELETE') throw new HttpsError('invalid-argument', 'Confirm account deletion first.');
  const authTime = Number(request.auth.token.auth_time);
  if (!Number.isFinite(authTime) || Date.now() / 1000 - authTime > 300) {
    throw new HttpsError('failed-precondition', 'Confirm your password or Google account again.');
  }
  const uid = request.auth.uid;
  const userRef = db.doc(`users/${uid}`);
  const jobRef = db.doc(`accountDeletionJobs/${uid}`);
  const profile = await userRef.get();
  const previousJob = await jobRef.get();
  const cid = profile.get('coupleId') || previousJob.get('coupleId');
  await jobRef.set({uid, coupleId: cid || null, requestedAt: FieldValue.serverTimestamp()}, {merge: true});
  let deleteCouple = false;
  let inviteCode;
  if (typeof cid === 'string') {
    const coupleRef = db.doc(`couples/${cid}`);
    await db.runTransaction(async (tx) => {
      // Firestore can rerun this callback after a concurrent join/cleanup.
      deleteCouple = false;
      inviteCode = undefined;
      const couple = await tx.get(coupleRef);
      const members = couple.get('memberIds') || [];
      if (couple.exists && couple.get('deletingUid') === uid) {
        deleteCouple = true;
        inviteCode = couple.get('inviteCode');
        return;
      }
      if (!couple.exists || !members.includes(uid)) return;
      const remaining = members.filter((member) => member !== uid);
      inviteCode = couple.get('inviteCode');
      deleteCouple = remaining.length === 0;
      if (remaining.length) {
        const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
        const nextCode = Array.from(randomBytes(8), (byte) => alphabet[byte % alphabet.length]).join('');
        tx.update(coupleRef, {memberIds: remaining, inviteCode: nextCode});
        tx.set(db.doc(`invites/${nextCode}`), {coupleId: cid, createdBy: remaining[0]});
      } else { tx.update(coupleRef, {memberIds: [], deletingUid: uid}); }
      tx.delete(coupleRef.collection('profiles').doc(uid));
      tx.delete(coupleRef.collection('locations').doc(uid));
    });
    if (inviteCode) await db.doc(`invites/${inviteCode}`).delete();
    if (deleteCouple) await db.recursiveDelete(coupleRef);
  }
  await userRef.delete();
  try { await getAuth().deleteUser(uid); }
  catch (error) { if (error.code !== 'auth/user-not-found') throw error; }
  await jobRef.delete();
  return {deleted: true};
});
