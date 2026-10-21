const assert = require('node:assert/strict');
assert(/^demo-/.test(process.env.GCLOUD_PROJECT || ''), 'Use a disposable demo project.');
for (const key of ['FIRESTORE_EMULATOR_HOST', 'FIREBASE_AUTH_EMULATOR_HOST']) {
  assert(/^(127\.0\.0\.1|localhost):\d+$/.test(process.env[key] || ''), `A local ${key} is required.`);
}
const endpoints = require('../index');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, Timestamp} = require('firebase-admin/firestore');
const db = getFirestore();
const auth = getAuth();
const request = (uid, extra = {}) => ({auth: {uid, token: {auth_time: Math.floor(Date.now() / 1000)}}, data: {confirmation: 'DELETE'}, ...extra});
const missingUser = async (uid) => {
  await assert.rejects(auth.getUser(uid), (error) => error.code === 'auth/user-not-found');
};

async function main() {
  await assert.rejects(endpoints.deleteOurlyAccount.run({data: {confirmation: 'DELETE'}}), (error) => error.code === 'unauthenticated');
  await assert.rejects(endpoints.deleteOurlyAccount.run(request('owner', {data: {confirmation: 'NO'}})), (error) => error.code === 'invalid-argument');
  await assert.rejects(endpoints.deleteOurlyAccount.run(request('owner', {auth: {uid: 'owner', token: {auth_time: 1}}})), (error) => error.code === 'failed-precondition');
  console.log('PASS account deletion rejects missing auth, missing consent, and stale reauthentication');

  for (const uid of ['owner', 'partner', 'last', 'other']) {
    await auth.createUser({uid, email: `${uid}@example.test`, password: 'test-password-123'});
  }
  await db.doc('couples/join-test').set({memberIds: ['other'], inviteCode: 'JOINCODE'});
  await db.doc('users/other').set({name: 'other', coupleId: 'join-test'});
  await db.doc('invites/JOINCODE').set({coupleId: 'join-test', createdBy: 'other'});
  await auth.createUser({uid: 'joiner', email: 'joiner@example.test', password: 'test-password-123'});
  await assert.rejects(endpoints.joinOurlyCouple.run({data: {code: 'JOINCODE'}}), (error) => error.code === 'unauthenticated');
  await assert.rejects(endpoints.joinOurlyCouple.run({auth: {uid: 'joiner'}, data: {code: 'BAD'}}), (error) => error.code === 'invalid-argument');
  await endpoints.joinOurlyCouple.run({auth: {uid: 'joiner'}, data: {code: 'JOINCODE'}});
  assert.deepEqual((await db.doc('couples/join-test').get()).get('memberIds'), ['other', 'joiner']);
  assert.equal((await db.doc('users/joiner').get()).get('coupleId'), 'join-test');
  assert.equal((await db.doc('invites/JOINCODE').get()).exists, false);
  await assert.rejects(endpoints.joinOurlyCouple.run({auth: {uid: 'owner'}, data: {code: 'JOINCODE'}}), (error) => error.code === 'not-found');
  console.log('PASS invite redemption requires authentication and a valid single-use code');
  await db.doc('couples/cleanup-duo').set({memberIds: ['owner', 'partner'], inviteCode: 'OLDCODE', createdAt: Timestamp.now()});
  await db.doc('invites/OLDCODE').set({coupleId: 'cleanup-duo', createdBy: 'owner'});
  for (const uid of ['owner', 'partner']) {
    await db.doc(`users/${uid}`).set({coupleId: 'cleanup-duo', name: uid, email: `${uid}@example.test`});
    await db.doc(`couples/cleanup-duo/profiles/${uid}`).set({uid, name: uid});
    await db.doc(`couples/cleanup-duo/locations/${uid}`).set({uid, sharing: true, latitude: 14, longitude: 121});
  }
  await db.doc('couples/cleanup-duo/memories/keep').set({title: 'Our memory', authorId: 'owner'});
  await endpoints.deleteOurlyAccount.run(request('owner', {data: {confirmation: 'DELETE', uid: 'other'}}));
  await missingUser('owner');
  assert.equal((await db.doc('users/owner').get()).exists, false);
  assert.equal((await db.doc('couples/cleanup-duo/profiles/owner').get()).exists, false);
  assert.equal((await db.doc('couples/cleanup-duo/locations/owner').get()).exists, false);
  assert.equal((await db.doc('couples/cleanup-duo/memories/keep').get()).exists, true);
  assert.equal((await db.doc('couples/cleanup-duo/profiles/partner').get()).exists, true);
  assert.equal((await db.doc('couples/cleanup-duo/locations/partner').get()).exists, true);
  assert.equal((await auth.getUser('other')).uid, 'other');
  const couple = await db.doc('couples/cleanup-duo').get();
  assert.deepEqual(couple.get('memberIds'), ['partner']);
  assert.notEqual(couple.get('inviteCode'), 'OLDCODE');
  assert.equal((await db.doc('invites/OLDCODE').get()).exists, false);
  assert.equal((await db.doc(`invites/${couple.get('inviteCode')}`).get()).get('createdBy'), 'partner');
  console.log('PASS deletion removes only its authenticated owner, keeps partner content, and rotates invitations');
  await endpoints.deleteOurlyAccount.run(request('owner'));
  console.log('PASS account deletion safely tolerates a repeated cleanup request');

  await db.doc('couples/cleanup-solo').set({memberIds: ['last'], inviteCode: 'LASTCODE'});
  await db.doc('invites/LASTCODE').set({coupleId: 'cleanup-solo', createdBy: 'last'});
  await db.doc('users/last').set({coupleId: 'cleanup-solo'});
  await db.doc('couples/cleanup-solo/memories/remove').set({title: 'No remaining member'});
  await endpoints.deleteOurlyAccount.run(request('last'));
  await missingUser('last');
  assert.equal((await db.doc('couples/cleanup-solo').get()).exists, false);
  assert.equal((await db.doc('couples/cleanup-solo/memories/remove').get()).exists, false);
  assert.equal((await db.doc('invites/LASTCODE').get()).exists, false);
  console.log('PASS last-member deletion cleans the abandoned shared space');
}
main().then(() => process.exit(0)).catch((error) => {console.error(error); process.exit(1);});
