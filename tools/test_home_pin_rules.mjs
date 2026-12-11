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
const bool = (value) => ({booleanValue: value});
const number = (value) => ({doubleValue: value});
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

const coupleId = `home-rules-${Date.now()}`;
const stamp = new Date().toISOString();
const seed = await commit(null, [{update: {
  name: doc(`couples/${coupleId}`),
  fields: {memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
    inviteCode: string('TESTCODE'), createdAt: timestamp(stamp)},
}}], true);
assert.equal(seed.status, 200, await seed.text());

const pin = (uid, lat = 14.6) => ({
  update: {
    name: doc(`couples/${coupleId}/homePins/${uid}`),
    fields: {uid: string(uid), latitude: number(lat), longitude: number(121),
      shared: bool(true), departureAlertsEnabled: bool(false)},
  },
  updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}],
});

const createPin = await commit('alice', [pin('alice')]);
const createBody = await createPin.text();
console.log('CREATE_STATUS', createPin.status, createBody);
assert.equal(createPin.status, 200, createBody);
const updatePin = await commit('alice', [pin('alice', 14.7)]);
assert.equal(updatePin.status, 200, await updatePin.text());
assert.equal((await commit('bob', [pin('bob', 14.8)])).status, 200);
assert.equal((await commit('bob', [pin('bob', 14.9)])).status, 200);
const readPin = await fetch(`${root}/couples/${coupleId}/homePins/alice`, {
  headers: {Authorization: `Bearer ${token('bob')}`},
});
const readBody = await readPin.text();
console.log('READ_STATUS', readPin.status, readBody);
assert.equal(readPin.status, 200, readBody);
const readPins = await fetch(`${root}/couples/${coupleId}/homePins`, {
  headers: {Authorization: `Bearer ${token('bob')}`},
});
assert.equal(readPins.status, 200, await readPins.text());
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins`, {
  headers: {Authorization: `Bearer ${token('alice')}`},
})).status, 200);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins/bob`, {
  headers: {Authorization: `Bearer ${token('alice')}`},
})).status, 200);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins`, {
  headers: {Authorization: `Bearer ${token('outsider')}`},
})).status, 403);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins`)).status, 403);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins/alice`)).status, 403);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins/alice`, {
  headers: {Authorization: `Bearer ${token('outsider')}`},
})).status, 403);
assert.equal((await commit('bob', [pin('alice', 15)])).status, 403);
assert.equal((await commit('alice', [pin('bob')])).status, 403);
assert.equal((await commit('outsider', [pin('outsider')])).status, 403);
assert.equal((await commit(null, [pin('alice')])).status, 403);
assert.equal((await commit('alice', [{update: {
  name: doc(`couples/${coupleId}/homePins/alice`),
  fields: {uid: string('alice'), latitude: number(91), longitude: number(121),
    shared: bool(true), departureAlertsEnabled: bool(false)},
}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}])).status, 403);
assert.equal((await commit('alice', [{update: {
  name: doc(`couples/${coupleId}/homePins/alice`),
  fields: {uid: string('alice'), latitude: number(14.7), longitude: number(121),
    shared: bool(true), departureAlertsEnabled: bool(false), extra: string('nope')},
}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}])).status, 403);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins/alice`, {
  method: 'DELETE', headers: {Authorization: `Bearer ${token('bob')}`},
})).status, 403);
assert.equal((await fetch(`${root}/couples/${coupleId}/homePins/alice`, {
  method: 'DELETE', headers: {Authorization: `Bearer ${token('alice')}`},
})).status, 200);
console.log('Home pin rules: allowed member read/owner write-delete and denied partner write/delete passed.');
