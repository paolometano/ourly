import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host));
const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => `${encode({alg: 'none', typ: 'JWT'})}.${encode({
  sub: uid, user_id: uid, aud: project,
  iss: `https://securetoken.google.com/${project}`,
  iat: 1, exp: 4102444800, auth_time: 1,
  firebase: {sign_in_provider: 'password', identities: {}},
})}.`;
const string = (value) => ({stringValue: value});
const integer = (value) => ({integerValue: String(value)});
const doc = (path) => `projects/${project}/databases/(default)/documents/${path}`;

async function commit(uid, writes, admin = false) {
  return fetch(`${root}:commit`, {
    method: 'POST',
    headers: {'Content-Type': 'application/json', Authorization: `Bearer ${admin ? 'owner' : token(uid)}`},
    body: JSON.stringify({writes}),
  });
}

const cid = `streak-rules-${Date.now()}`;
const seed = await commit(null, [{update: {name: doc(`couples/${cid}`), fields: {
  memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
  inviteCode: string('TESTCODE'), createdAt: {timestampValue: new Date().toISOString()},
}}}, {update: {name: doc(`couples/${cid}/streak/state`), fields: {
  currentStreak: integer(7), longestStreak: integer(7),
}}}], true);
assert.equal(seed.status, 200, await seed.text());

const read = (uid, path) => fetch(`${root}/${path}`, {headers: {Authorization: `Bearer ${token(uid)}`}});
assert.equal((await read('alice', `couples/${cid}/streak/state`)).status, 200);
assert.equal((await read('bob', `couples/${cid}/streak/state`)).status, 200);
assert.equal((await read('outsider', `couples/${cid}/streak/state`)).status, 403);
assert.equal((await fetch(`${root}/couples/${cid}/streak/state`)).status, 403);

const clientStateWrite = {update: {name: doc(`couples/${cid}/streak/state`), fields: {
  currentStreak: integer(999), longestStreak: integer(999),
}}};
assert.equal((await commit('alice', [clientStateWrite])).status, 403);
assert.equal((await commit('bob', [clientStateWrite])).status, 403);
assert.equal((await commit('outsider', [clientStateWrite])).status, 403);
assert.equal((await commit(null, [clientStateWrite])).status, 403);

const remove = (uid, path) => commit(uid, [{delete: doc(path)}]);
assert.equal((await remove('alice', `couples/${cid}/streak/state`)).status, 403);
assert.equal((await remove('bob', `couples/${cid}/streak/state`)).status, 403);

const fakeEvent = {update: {name: doc(`couples/${cid}/streakEvents/fake`), fields: {uid: string('alice')}}};
assert.equal((await commit('alice', [fakeEvent])).status, 403);
assert.equal((await commit('bob', [fakeEvent])).status, 403);
assert.equal((await read('alice', `couples/${cid}/streakEvents/fake`)).status, 403);
assert.equal((await read('bob', `couples/${cid}/streakEvents/fake`)).status, 403);

console.log('Streak rules: both members can read state; member, outsider, and unauthenticated writes are denied; streak events remain server-only.');
