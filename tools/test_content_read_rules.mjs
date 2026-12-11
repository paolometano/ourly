import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Set FIRESTORE_EMULATOR_HOST to a local Firestore emulator.');

const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => {
  const now = Math.floor(Date.now() / 1000);
  return `${encode({alg: 'none', typ: 'JWT'})}.${encode({
    sub: uid, user_id: uid, aud: project,
    iss: `https://securetoken.google.com/${project}`,
    iat: now, exp: now + 3600, auth_time: now,
    firebase: {sign_in_provider: 'password', identities: {}},
  })}.`;
};
const string = (value) => ({stringValue: value});
const timestamp = (value) => ({timestampValue: value});
const fields = (value) => Object.fromEntries(Object.entries(value).map(([key, item]) => [
  key, typeof item === 'string' ? string(item) : item,
]));
const name = (path) => `projects/${project}/databases/(default)/documents/${path}`;

async function commit(uid, writes) {
  const response = await fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${token(uid)}`,
    },
    body: JSON.stringify({writes}),
  });
  return {status: response.status, text: await response.text()};
}

const path = 'users/alice/contentReads/current';
const now = timestamp(new Date(Date.now() - 2000).toISOString());
let result = await commit('alice', [{update: {name: name('users/alice'), fields: {
  arbitraryAdminField: string('must-be-rejected'),
}}}]);
assert.equal(result.status, 403, 'users without a valid profile cannot use arbitrary writes');

// Seed the user document with the emulator owner, then exercise the scoped cursor.
const seed = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
  body: JSON.stringify({writes: [{update: {
    name: name('users/alice'),
    fields: {coupleId: string('c1')},
  }}]}),
});
assert.equal(seed.status, 200, await seed.text());

result = await commit('alice', [{update: {name: name(path), fields: fields({chat: now})}}]);
assert.equal(result.status, 200, result.text);
const newer = timestamp(new Date(Date.now() - 1000).toISOString());
result = await commit('alice', [{update: {name: name(path), fields: fields({chat: newer})}}]);
assert.equal(result.status, 200, result.text);
result = await commit('alice', [{update: {name: name(path), fields: fields({chat: now})}}]);
assert.equal(result.status, 403, 'read cursors must never move backwards');
result = await commit('bob', [{update: {name: name(path), fields: fields({chat: now})}}]);
assert.equal(result.status, 403, 'another user cannot update the read cursor');
result = await commit('alice', [{update: {name: name(path), fields: fields({chat: 'not-a-timestamp'})}}]);
assert.equal(result.status, 403, 'read cursors must contain timestamps');
console.log('PASS content read cursor ownership and validation');
