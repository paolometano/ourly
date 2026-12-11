import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Use a local Firestore emulator only.');

const project = 'demo-ourly-media-trusted-poc';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => {
  const now = Math.floor(Date.now() / 1000);
  return `${encode({alg: 'none', typ: 'JWT'})}.${encode({
    sub: uid,
    user_id: uid,
    aud: project,
    iss: `https://securetoken.google.com/${project}`,
    iat: now,
    exp: now + 3600,
    auth_time: now,
    firebase: {sign_in_provider: 'password', identities: {}},
  })}.`;
};
const name = (path) =>
  `projects/${project}/databases/(default)/documents/${path}`;
const string = (value) => ({stringValue: value});
const integer = (value) => ({integerValue: String(value)});
const bool = (value) => ({booleanValue: value});
const fields = (value) => Object.fromEntries(
  Object.entries(value).map(([key, item]) => [key, item]),
);
const set = (path, data) => ({update: {name: name(path), fields: fields(data)}});

async function get(path, {uid, admin = false} = {}) {
  const response = await fetch(`${root}/${path}`, {
    headers: uid || admin
      ? {Authorization: `Bearer ${admin ? 'owner' : token(uid)}`}
      : {},
  });
  return {status: response.status, body: await response.text()};
}

async function commit(uid, writes, admin = false) {
  const response = await fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(uid || admin
        ? {Authorization: `Bearer ${admin ? 'owner' : token(uid)}`}
        : {}),
    },
    body: JSON.stringify({writes}),
  });
  return {status: response.status, body: await response.text()};
}

async function expectCommit(label, expected, uid, writes, admin = false) {
  const result = await commit(uid, writes, admin);
  assert.equal(result.status, expected, `${label}: ${result.body}`);
  console.log(`PASS ${label}`);
}

async function expectGet(label, expected, path, options) {
  const result = await get(path, options);
  assert.equal(result.status, expected, `${label}: ${result.body}`);
  console.log(`PASS ${label}`);
}

const cid = 'trusted-media-room';
const assetId = '0123456789abcdef0123456789abcdef';
const assetPath = `couples/${cid}/mediaPocAssets/${assetId}`;
const manifest = {
  ownerUid: string('alice'),
  coupleId: string(cid),
  memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
  purpose: string('memory'),
  mimeType: string('image/png'),
  byteCount: integer(8),
  chunkCount: integer(1),
  chunkByteCounts: {arrayValue: {values: [integer(8)]}},
  sha256: string('a'.repeat(64)),
  uploadId: string('12345678-1234-4234-8234-123456789abc'),
  verified: bool(true),
  schemaVersion: integer(1),
  createdAt: {timestampValue: new Date().toISOString()},
};
const chunk = {
  ownerUid: string('alice'),
  index: integer(0),
  chunkCount: integer(1),
  byteCount: integer(8),
  payload: {bytesValue: 'iVBORw0KGgo='},
};

await expectCommit('admin seeds couple members and trusted asset', 200, null, [
  set(`couples/${cid}`, {
    memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
  }),
  set('users/alice', {coupleId: string(cid)}),
  set('users/bob', {coupleId: string(cid)}),
  set(`couples/${cid}/mediaPocAssets/${assetId}`, manifest),
  set(`couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, chunk),
  set(`couples/${cid}/mediaPocAssets/unverified`, {
    ...manifest,
    verified: bool(false),
  }),
], true);

await expectGet('current owner can read trusted manifest', 200, assetPath, {uid: 'alice'});
await expectGet('current partner can read trusted manifest', 200, assetPath, {uid: 'bob'});
await expectGet('current member can read trusted chunk', 200,
  `${assetPath}/chunks/0`, {uid: 'bob'});
await expectGet('manifest listing denied', 403,
  `couples/${cid}/mediaPocAssets`, {uid: 'alice'});
await expectGet('unverified manifest hidden', 403,
  `couples/${cid}/mediaPocAssets/unverified`, {uid: 'alice'});

await expectCommit('client cannot create a manifest', 403, 'alice', [
  set(`couples/${cid}/mediaPocAssets/11111111111111111111111111111111`, manifest),
]);
await expectCommit('client cannot upload or forge a chunk', 403, 'alice', [
  set(`couples/${cid}/mediaPocAssets/22222222222222222222222222222222/chunks/0`, {
    ...chunk,
    ownerUid: string('alice'),
  }),
]);
await expectCommit('client cannot overwrite trusted manifest', 403, 'alice', [
  set(assetPath, {...manifest, sha256: string('0'.repeat(64))}),
]);
await expectCommit('client cannot delete trusted manifest', 403, 'alice', [
  {delete: name(assetPath)},
]);
await expectCommit('client cannot delete trusted chunk', 403, 'alice', [
  {delete: name(`${assetPath}/chunks/0`)},
]);

await expectCommit('admin models trusted Worker publication', 200, null, [
  set(`couples/${cid}/mediaPocAssets/33333333333333333333333333333333`, manifest),
  set(`couples/${cid}/mediaPocAssets/33333333333333333333333333333333/chunks/0`, chunk),
], true);
await expectGet('outsider cannot read trusted asset', 403, assetPath, {uid: 'mallory'});
await expectGet('cross-couple path denied', 403,
  `couples/other-room/mediaPocAssets/${assetId}`, {uid: 'alice'});

await expectCommit('admin revokes former partner membership', 200, null, [
  set(`couples/${cid}`, {
    memberIds: {arrayValue: {values: [string('alice')]}},
  }),
  set('users/bob', {coupleId: {nullValue: null}}),
], true);
await expectGet('former partner denied manifest immediately', 403, assetPath, {uid: 'bob'});
await expectGet('former partner denied chunk immediately', 403,
  `${assetPath}/chunks/0`, {uid: 'bob'});
await expectGet('unpaired remaining member denied by two-member check', 403,
  assetPath, {uid: 'alice'});
await expectCommit('admin models a new partner joining the retained couple id', 200, null, [
  set(`couples/${cid}`, {
    memberIds: {arrayValue: {values: [string('alice'), string('carol')]}},
  }),
  set('users/carol', {coupleId: string(cid)}),
], true);
await expectGet('new partner cannot read previous relationship media', 403,
  assetPath, {uid: 'carol'});
await expectGet('old owner cannot resume access to stale member snapshot', 403,
  assetPath, {uid: 'alice'});
console.log('PASS trusted asset bytes remain in storage until privileged cleanup');
