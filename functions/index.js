'use strict';
const {randomBytes} = require('node:crypto');
const {initializeApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, FieldValue, Timestamp} = require('firebase-admin/firestore');
const {getMessaging} = require('firebase-admin/messaging');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {onDocumentCreated} = require('firebase-functions/v2/firestore');
const {onSchedule} = require('firebase-functions/v2/scheduler');
const {
  notificationFor,
  notificationIdFor,
  claimNotificationDelivery,
  buildFcmMessage,
} = require('./notification_policy');
initializeApp();
const db = getFirestore();
const region = 'asia-southeast1';

async function notifyMembers(cid, kind, data, {reminder = false, eventId = ''} = {}) {
  const couple = await db.doc(`couples/${cid}`).get();
  const members = couple.get('memberIds') || [];
  const actor = data.senderId || data.authorId;
  const sender = actor ? await db.doc(`couples/${cid}/profiles/${actor}`).get() : null;
  for (const uid of members) {
    if (uid === actor) continue;
    const ref = db.doc(`users/${uid}`);
    const user = await ref.get();
    if (!user.exists) continue;
    const payload = notificationFor(kind, data, user.get('notificationPreferences') || {}, reminder);
    if (payload && kind === 'messages' && sender?.get('name')) {
      payload.title = String(sender.get('name')).slice(0, 60);
    }
    if (!payload) continue;
    const notificationId = notificationIdFor(eventId);
    const notificationRef = ref.collection('notifications').doc(notificationId);
    const notification = {
      title: String(payload.title).slice(0, 120),
      body: String(payload.body).slice(0, 160),
      type: kind,
      category: String(data.category || ''),
      coupleId: cid,
      eventId,
      createdAt: FieldValue.serverTimestamp(),
      readAt: null,
    };
    const shouldDeliver = await db.runTransaction((transaction) =>
      claimNotificationDelivery(
        transaction,
        notificationRef,
        notification,
      ));
    if (!shouldDeliver) continue;
    const tokens = [...new Set((user.get('fcmTokens') || []).filter((token) => typeof token === 'string'))].slice(0, 500);
    if (!tokens.length) {
      await notificationRef.update({
        deliveryState: 'skipped',
        deliveryLeaseUntil: FieldValue.delete(),
      });
      continue;
    }
    const response = await getMessaging().sendEachForMulticast(buildFcmMessage(
      tokens,
      payload,
      {
        category: data.category,
        coupleId: cid,
        eventId,
        notificationId,
        recipientUid: uid,
        senderUid: actor,
        type: kind,
      },
    ));
    const invalid = tokens.filter((_, index) => ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']
      .includes(response.responses[index].error?.code));
    if (invalid.length) await ref.update({fcmTokens: FieldValue.arrayRemove(...invalid)});
    const temporaryFailure = response.responses.find((item) => item.error &&
      !['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(item.error.code));
    if (temporaryFailure) throw temporaryFailure.error;
    await notificationRef.update({
      deliveryState: 'sent',
      deliveredAt: FieldValue.serverTimestamp(),
      deliveryLeaseUntil: FieldValue.delete(),
    });
  }
}

exports.notifyPartner = onDocumentCreated({
  document: 'couples/{cid}/{kind}/{id}', region, retry: true, maxInstances: 3,
}, async (event) => {
  const {cid, kind} = event.params;
  if (!['messages', 'plans', 'notes', 'memories'].includes(kind) || !event.data) return;
  const data = event.data.data();
  await notifyMembers(cid, kind, data, {eventId: `${cid}/${kind}/${event.params.id}`});
});

exports.notifyPartnerHomeDeparture = onDocumentCreated({
  document: 'couples/{cid}/homeDepartures/{id}', region, retry: true, maxInstances: 3,
}, async (event) => {
  if (!event.data) return;
  const {cid} = event.params;
  const data = event.data.data();
  if (data.transition !== 'exit' || typeof data.uid !== 'string') return;
  await notifyMembers(cid, 'departure', {
    ...data,
    senderId: data.uid,
  }, {eventId: `${cid}/homeDepartures/${event.params.id}`});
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
