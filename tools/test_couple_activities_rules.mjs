import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host), 'Use a local Firestore emulator.');
const project = 'demo-ourly-activities';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => {
  const now = Math.floor(Date.now() / 1000);
  return `${encode({alg: 'none', typ: 'JWT'})}.${encode({sub: uid, user_id: uid, aud: project, iss: `https://securetoken.google.com/${project}`, iat: now, exp: now + 3600, auth_time: now, firebase: {sign_in_provider: 'password', identities: {}}})}.`;
};
const string = (value) => ({stringValue: value});
const integer = (value) => ({integerValue: String(value)});
const bool = (value) => ({booleanValue: value});
const nil = () => ({nullValue: null});
const stamp = (value = new Date().toISOString()) => ({timestampValue: value});
const name = (path) => `projects/${project}/databases/(default)/documents/${path}`;
const auth = (uid, admin = false) => ({Authorization: `Bearer ${admin ? 'owner' : token(uid)}`});

async function call(path, {uid, method = 'GET'} = {}) {
  const response = await fetch(`${root}/${path}`, {method, headers: {'Content-Type': 'application/json', ...(uid ? auth(uid) : {})}});
  return {status: response.status, text: await response.text()};
}
async function commit(uid, writes, admin = false) {
  const response = await fetch(`${root}:commit`, {method: 'POST', headers: {'Content-Type': 'application/json', ...auth(uid, admin)}, body: JSON.stringify({writes})});
  return {status: response.status, text: await response.text()};
}
const set = (path, fields, transforms = []) => ({update: {name: name(path), fields}, ...(transforms.length ? {updateTransforms: transforms.map((fieldPath) => ({fieldPath, setToServerValue: 'REQUEST_TIME'}))} : {})});

const cid = 'activities-room';
let result = await commit('owner', [set(`couples/${cid}`, {memberIds: {arrayValue: {values: [string('alice'), string('bob')]}}, inviteCode: string('TESTCODE'), createdAt: stamp()})], true);
assert.equal(result.status, 200, result.text);

const day = `couples/${cid}/dailyQuestions/2026-10-24`;
const answer = (uid, text) => set(`${day}/answers/${uid}`, {uid: string(uid), text: string(text)}, ['createdAt']);
result = await commit('alice', [set(day, {dayKey: string('2026-10-24'), questionId: integer(4)}, ['createdAt']), answer('alice', 'A thoughtful answer')]);
assert.equal(result.status, 200, `daily question create: ${result.text}`);
result = await call(`${day}/answers/alice`, {uid: 'bob'});
assert.equal(result.status, 403, 'partner answer must remain private before own submission');
result = await commit('bob', [answer('bob', 'Another thoughtful answer')]);
assert.equal(result.status, 200, result.text);
result = await call(`${day}/answers/alice`, {uid: 'bob'});
assert.equal(result.status, 200, 'both answers should reveal after both submit');
result = await commit('alice', [answer('alice', 'duplicate')]);
assert.equal(result.status, 403, 'answers are create-once');
result = await commit('eve', [answer('eve', 'outsider')]);
assert.equal(result.status, 403, 'outsider answers must fail');
console.log('PASS daily answer privacy, one-time submission, and membership');

const commonAudit = (uid) => ({createdBy: string(uid), updatedBy: string(uid)});
const auditTransforms = ['createdAt', 'updatedAt'];
const specialPath = `couples/${cid}/specialDates/date-1`;
const special = (uid, extra = {}) => set(specialPath, {title: string('Birthday'), type: string('birthday'), date: stamp('2026-12-01T16:00:00Z'), yearly: bool(true), reminderEnabled: bool(false), ...commonAudit(uid), ...extra}, auditTransforms);
result = await commit('alice', [special('alice')]);
assert.equal(result.status, 200, result.text);
result = await commit('eve', [set(`couples/${cid}/specialDates/outsider`, {title: string('No'), type: string('custom'), date: stamp(), yearly: bool(false), reminderEnabled: bool(false), ...commonAudit('eve')}, auditTransforms)]);
assert.equal(result.status, 403, 'outsider special dates must fail');
result = await commit('alice', [set(`couples/${cid}/specialDates/invalid`, {title: string('Invalid'), type: string('system'), date: stamp(), yearly: bool(false), reminderEnabled: bool(false), ...commonAudit('alice'), extra: string('pollution')}, auditTransforms)]);
assert.equal(result.status, 403, 'invalid special-date payload must fail');
console.log('PASS special dates validate membership and schema');

const bucketPath = `couples/${cid}/bucketItems/goal-1`;
const bucketFields = {title: string('Visit Batanes'), description: string('Together'), category: string('travel'), targetDate: nil(), photoUrl: string('https://res.cloudinary.com/b8nacntv/image/upload/v1/ourly/bucket/activities-room/0123456789abcdef0123/12345678-1234-4234-8234-123456789abc.jpg'), photoPublicId: string('ourly/bucket/activities-room/0123456789abcdef0123/12345678-1234-4234-8234-123456789abc'), completed: bool(false), completedBy: nil(), completedAt: nil(), ...commonAudit('alice')};
result = await commit('alice', [set(bucketPath, bucketFields, auditTransforms)]);
assert.equal(result.status, 200, result.text);
const updatedBucketFields = {
  ...bucketFields,
  photoUrl: string('https://res.cloudinary.com/b8nacntv/image/upload/v1/ourly/bucket/activities-room/updated.jpg'),
  photoPublicId: string('ourly/bucket/activities-room/updated'),
};
result = await commit('alice', [set(`couples/${cid}/bucketItems/photo-update`, updatedBucketFields, auditTransforms)]);
assert.equal(result.status, 200, `legitimate bucket photo update: ${result.text}`);
result = await commit('eve', [set(`couples/${cid}/bucketItems/outsider`, bucketFields, auditTransforms)]);
assert.equal(result.status, 403, 'outsider cannot create a bucket item with media');
result = await commit('alice', [set(`couples/${cid}/bucketItems/invalid-media`, {...bucketFields, photoPublicId: string('ourly/chat/activities-room/asset')}, auditTransforms)]);
assert.equal(result.status, 403, 'bucket items cannot reference media from another purpose');
result = await commit('alice', [set(`couples/${cid}/bucketItems/invalid-type`, {...bucketFields, photoPublicId: integer(123)}, auditTransforms)]);
assert.equal(result.status, 403, 'bucket media public IDs must be strings');
const fixedCreated = stamp('2026-10-24T00:00:00Z');
// Seed a stable valid item so update tests can preserve immutable timestamps.
result = await commit('owner', [set(bucketPath, {...bucketFields, createdAt: fixedCreated, updatedAt: fixedCreated})], true);
assert.equal(result.status, 200, result.text);
result = await commit('bob', [set(bucketPath, {...bucketFields, createdAt: fixedCreated, updatedBy: string('bob'), completed: bool(true), completedBy: string('bob')}, ['completedAt', 'updatedAt'])]);
assert.equal(result.status, 200, `complete bucket item: ${result.text}`);
result = await commit('alice', [set(bucketPath, {...bucketFields, createdAt: fixedCreated, completed: bool(true), completedBy: string('eve')}, ['completedAt', 'updatedAt'])]);
assert.equal(result.status, 403, 'completion identity spoofing must fail');
console.log('PASS bucket-list creation and completion transitions are validated');

const milestonePath = `couples/${cid}/milestones/milestone-1`;
const milestone = (uid, extra = {}) => set(milestonePath, {title: string('First date'), description: string('A lovely day'), type: string('firstDate'), date: stamp('2025-05-01T16:00:00Z'), memoryId: string(''), ...commonAudit(uid), ...extra}, auditTransforms);
result = await commit('bob', [milestone('bob')]);
assert.equal(result.status, 200, result.text);
result = await commit('alice', [set(`couples/${cid}/milestones/invalid`, {title: string('Invalid'), description: string(''), type: string('unknown'), date: stamp(), memoryId: string('missing'), ...commonAudit('alice')}, auditTransforms)]);
assert.equal(result.status, 403, 'invalid milestone and missing Memory reference must fail');
result = await call(milestonePath, {uid: 'eve'});
assert.equal(result.status, 403, 'outsider milestone reads must fail');
console.log('PASS milestones validate schema, references, and membership');

result = await commit('owner', [set(`couples/${cid}`, {memberIds: {arrayValue: {values: [string('alice')]}}, inviteCode: string('TESTCODE'), createdAt: stamp()})], true);
assert.equal(result.status, 200, result.text);
for (const path of [day, specialPath, bucketPath, milestonePath]) {
  result = await call(path, {uid: 'bob'});
  assert.equal(result.status, 403, `former partner read must fail for ${path}`);
}
result = await commit('bob', [set(`couples/${cid}/specialDates/former`, {title: string('No'), type: string('custom'), date: stamp(), yearly: bool(false), reminderEnabled: bool(false), ...commonAudit('bob')}, auditTransforms)]);
assert.equal(result.status, 403, 'former partner writes must fail');
console.log('PASS former partner access is revoked across Couple Activities');
