import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Use a local Firestore emulator.');

const project = 'ourly-fefb7';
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
const string = (value) => ({stringValue: value});
const bool = (value) => ({booleanValue: value});
const nullValue = () => ({nullValue: null});
const documentName = (path) =>
  `projects/${project}/databases/(default)/documents/${path}`;
const commit = async (uid, writes, admin = false) => fetch(`${root}:commit`, {
  method: 'POST',
  headers: {
    'Content-Type': 'application/json',
    Authorization: `Bearer ${admin ? 'owner' : token(uid)}`,
  },
  body: JSON.stringify({writes}),
});
const set = (path, fields, transforms = []) => ({
  update: {name: documentName(path), fields},
  ...(transforms.length
    ? {updateTransforms: transforms.map((fieldPath) => ({
      fieldPath,
      setToServerValue: 'REQUEST_TIME',
    }))}
    : {}),
});

const cid = `bucket-media-${Date.now().toString(36)}`;
const path = `couples/${cid}/bucketItems/photo`;
const couple = {
  memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
};
const base = {
  title: string('Visit Batanes'),
  description: string('Together'),
  category: string('travel'),
  targetDate: nullValue(),
  photoUrl: string('https://res.cloudinary.com/b8nacntv/image/upload/v1/ourly/bucket/photo.jpg'),
  photoPublicId: string('ourly/bucket/photo'),
  completed: bool(false),
  completedBy: nullValue(),
  completedAt: nullValue(),
  createdBy: string('alice'),
  updatedBy: string('alice'),
};

let response = await commit('owner', [set(`couples/${cid}`, couple)], true);
assert.equal(response.status, 200, await response.text());

response = await commit('alice', [set(path, base, ['createdAt', 'updatedAt'])]);
assert.equal(response.status, 200, `legitimate Bucket photo create: ${await response.text()}`);
console.log('PASS legitimate Bucket photo create');

response = await commit('eve', [set(`couples/${cid}/bucketItems/outsider`, base, ['createdAt', 'updatedAt'])]);
assert.equal(response.status, 403, 'outsider Bucket photo create must be denied');
console.log('PASS outsider Bucket photo create denied');

response = await commit('alice', [set(`couples/${cid}/bucketItems/wrong-purpose`, {
  ...base,
  photoPublicId: string('ourly/chat/photo'),
}, ['createdAt', 'updatedAt'])]);
assert.equal(response.status, 403, 'wrong-purpose Bucket photo ID must be denied');
console.log('PASS wrong-purpose Bucket photo ID denied');

response = await commit('alice', [set(`couples/${cid}/bucketItems/wrong-type`, {
  ...base,
  photoPublicId: {integerValue: '7'},
}, ['createdAt', 'updatedAt'])]);
assert.equal(response.status, 403, 'non-string Bucket photo ID must be denied');
console.log('PASS non-string Bucket photo ID denied');
