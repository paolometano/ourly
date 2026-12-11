import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host));
const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => `${encode({alg: 'none', typ: 'JWT'})}.${encode({sub: uid, user_id: uid, aud: project, iss: `https://securetoken.google.com/${project}`, iat: 1, exp: 4102444800, auth_time: 1, firebase: {sign_in_provider: 'password', identities: {}}})}.`;
const string = (value) => ({stringValue: value});
const bool = (value) => ({booleanValue: value});
const number = (value) => ({doubleValue: value});
const timestamp = (value) => ({timestampValue: value});
const doc = (path) => `projects/${project}/databases/(default)/documents/${path}`;
async function commit(uid, writes, admin = false) {
  return fetch(`${root}:commit`, {method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${admin ? 'owner' : token(uid)}`}, body: JSON.stringify({writes})});
}
const cid = `live-rules-${Date.now()}`;
const stamp = new Date().toISOString();
assert.equal((await commit(null, [{update: {name: doc(`couples/${cid}`), fields: {memberIds: {arrayValue: {values: [string('alice'), string('bob')]}}, inviteCode: string('TESTCODE'), createdAt: timestamp(stamp)}}}], true)).status, 200);
const active = (uid, latitude = 14.6) => ({update: {name: doc(`couples/${cid}/liveLocations/${uid}`), fields: {sharingEnabled: bool(true), latitude: number(latitude), longitude: number(121), accuracyMeters: number(10), capturedAt: timestamp(new Date().toISOString())}}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]});
const stopped = (uid) => ({update: {name: doc(`couples/${cid}/liveLocations/${uid}`), fields: {sharingEnabled: bool(false)}}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]});
assert.equal((await commit('alice', [active('alice')])).status, 200);
assert.equal((await fetch(`${root}/couples/${cid}/liveLocations/alice`, {headers: {Authorization: `Bearer ${token('bob')}`}})).status, 200);
assert.equal((await commit('bob', [active('alice')])).status, 403);
assert.equal((await commit('outsider', [active('outsider')])).status, 403);
assert.equal((await commit('alice', [active('alice', 91)])).status, 403);
const stale = active('alice');
stale.update.fields.capturedAt = timestamp(new Date(Date.now() - 5 * 60_000).toISOString());
assert.equal((await commit('alice', [stale])).status, 403);
assert.equal((await commit('alice', [stopped('alice')])).status, 200);
const stoppedWithCoordinates = stopped('alice');
stoppedWithCoordinates.update.fields.latitude = number(14.6);
assert.equal((await commit('alice', [stoppedWithCoordinates])).status, 403);
console.log('Live location rules: owner lifecycle, partner visibility, membership, validation, and coordinate clearing passed.');
