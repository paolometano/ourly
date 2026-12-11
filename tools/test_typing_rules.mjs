import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(
  host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Set FIRESTORE_EMULATOR_HOST to a local Firestore emulator.',
);

const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => `${encode({alg: 'none', typ: 'JWT'})}.${encode({
  sub: uid,
  user_id: uid,
  aud: project,
  iss: `https://securetoken.google.com/${project}`,
  iat: 1,
  exp: 4102444800,
  auth_time: 1,
  firebase: {sign_in_provider: 'password', identities: {}},
})}.`;
const string = (value) => ({stringValue: value});
const bool = (value) => ({booleanValue: value});
const timestamp = (value) => ({timestampValue: value});
const doc = (path) => `projects/${project}/databases/(default)/documents/${path}`;

async function commit(uid, writes, admin = false) {
  return fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(admin || uid != null
        ? {Authorization: `Bearer ${admin ? 'owner' : token(uid)}`}
        : {}),
    },
    body: JSON.stringify({writes}),
  });
}

async function read(path, uid, method = 'GET') {
  return fetch(`${root}/${path}`, {
    method,
    ...(uid == null ? {} : {headers: {Authorization: `Bearer ${token(uid)}`}}),
  });
}

const coupleId = `typing-rules-${Date.now()}`;
const otherCoupleId = `${coupleId}-other`;
const seedCouple = async (id, memberIds) => commit(null, [{
  update: {
    name: doc(`couples/${id}`),
    fields: {
      memberIds: {arrayValue: {values: memberIds.map(string)}},
    },
  },
}], true);

for (const [id, memberIds] of [
  [coupleId, ['alice', 'bob']],
  [otherCoupleId, ['eve', 'mallory']],
]) {
  const response = await seedCouple(id, memberIds);
  assert.equal(response.status, 200, await response.text());
}

const typingPath = `couples/${coupleId}/typing`;
const typingWrite = (documentUid, {
  uid = documentUid,
  isTyping = true,
  extraFields = {},
  useServerTimestamp = true,
} = {}, id = coupleId) => ({
  update: {
    name: doc(`couples/${id}/typing/${documentUid}`),
    fields: {uid: string(uid), isTyping: bool(isTyping), ...extraFields},
  },
  ...(useServerTimestamp
    ? {updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}
    : {}),
});

for (const uid of ['alice', 'bob']) {
  const response = await commit(uid, [typingWrite(uid)]);
  assert.equal(response.status, 200, `Member create (${uid}): ${await response.text()}`);
}
assert.equal(
  (await commit('alice', [typingWrite('alice', {isTyping: false})])).status,
  200,
  'Owner can update their existing typing document to stop typing',
);
assert.equal(
  (await commit('alice', [typingWrite('alice')])).status,
  200,
  'Owner can update their existing typing document for a heartbeat',
);
console.log('PASS members can create, read, and query typing documents');
console.log('PASS owners can update typing start/stop heartbeats');

for (const uid of ['alice', 'bob']) {
  assert.equal((await read(`${typingPath}/${uid}`, uid)).status, 200);
  assert.equal((await read(typingPath, uid)).status, 200);
}
assert.equal((await read(`${typingPath}/alice`, 'eve')).status, 403);
assert.equal((await read(typingPath, 'eve')).status, 403);
assert.equal((await read(`${typingPath}/alice`, null)).status, 403);
assert.equal((await read(typingPath, null)).status, 403);
assert.equal((await commit('eve', [typingWrite('eve', {}, otherCoupleId)])).status, 200);
assert.equal(
  (await read(`couples/${otherCoupleId}/typing/eve`, 'eve')).status,
  200,
);
assert.equal(
  (await read(`couples/${otherCoupleId}/typing`, 'eve')).status,
  200,
);
console.log('PASS reads require membership in the specific couple');

assert.equal(
  (await commit('bob', [typingWrite('alice')])).status,
  403,
  'Partner cannot overwrite another member typing document',
);
assert.equal(
  (await commit('eve', [typingWrite('eve')])).status,
  403,
  'A member of another couple cannot write here',
);
assert.equal(
  (await commit(null, [typingWrite('alice')])).status,
  403,
  'Unauthenticated users cannot write typing documents',
);
assert.equal(
  (await commit('alice', [typingWrite('alice', {uid: 'bob'})])).status,
  403,
  'Document UID must match its owner',
);
assert.equal(
  (await commit('alice', [typingWrite('alice', {extraFields: {draft: string('secret')}})])).status,
  403,
  'Typing documents cannot contain extra fields',
);
assert.equal(
  (await commit('alice', [typingWrite('alice', {extraFields: {isTyping: string('yes')}})])).status,
  403,
  'Typing state must be a boolean',
);
assert.equal(
  (await commit('alice', [typingWrite('alice', {
    extraFields: {updatedAt: timestamp('2000-01-01T00:00:00Z')},
    useServerTimestamp: false,
  })])).status,
  403,
  'Typing updates must use a server timestamp',
);
assert.equal(
  (await read(`${typingPath}/alice`, 'alice', 'DELETE')).status,
  403,
  'Client deletion is not an allowed typing operation',
);
console.log('PASS cross-user, unrelated-couple, unauthenticated, malformed, and delete attempts denied');
