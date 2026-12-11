import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Set FIRESTORE_EMULATOR_HOST to a local Firestore emulator.');

const project = 'demo-ourly-watch';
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
const integer = (value) => ({integerValue: String(value)});
const bool = (value) => ({booleanValue: value});
const field = (value) => {
  if (typeof value === 'string') return string(value);
  if (typeof value === 'boolean') return bool(value);
  if (Number.isInteger(value)) return integer(value);
  return value;
};
const fields = (values) => Object.fromEntries(
  Object.entries(values).map(([key, value]) => [key, field(value)]),
);
const name = (path) => `projects/${project}/databases/(default)/documents/${path}`;

async function call(path, {uid, admin = false, method = 'GET', body} = {}) {
  const response = await fetch(`${root}/${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(uid || admin ? {Authorization: `Bearer ${admin ? 'owner' : token(uid)}`} : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return {status: response.status, text: await response.text()};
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
  return {status: response.status, text: await response.text()};
}

const cid = 'watch-room';
const statePath = `couples/${cid}/watch/state`;
const reactionsPath = `couples/${cid}/watchReactions`;
const stamp = {timestampValue: new Date().toISOString()};
let result = await commit(null, [{update: {name: name(`couples/${cid}`), fields: {
  memberIds: {arrayValue: {values: [string('alice'), string('bob')]}},
  inviteCode: string('TESTCODE'), createdAt: stamp,
}}}], true);
assert.equal(result.status, 200, result.text);
result = await commit(null, [{update: {name: name('couples/unrelated-room'), fields: {
  memberIds: {arrayValue: {values: [string('charlie'), string('dana')]}},
  inviteCode: string('OTHERTEST'), createdAt: stamp,
}}}], true);
assert.equal(result.status, 200, result.text);

const stateWrite = (uid, revision, videoId = 'dQw4w9WgXcQ', overrides = {}) => ({
  update: {name: name(statePath), fields: {
    videoId: string(videoId), playing: bool(true), positionMs: integer(12000),
    revision: integer(revision), updatedBy: string(uid), ...fields(overrides),
  }},
  updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}],
});

result = await call(statePath);
assert.equal(result.status, 403, 'unauthenticated room reads must fail');
result = await commit('alice', [stateWrite('alice', 1)]);
assert.equal(result.status, 200, `member creates state: ${result.text}`);
console.log('PASS authenticated member creates the room playback state');

result = await call(statePath, {uid: 'bob'});
assert.equal(result.status, 200, result.text);
result = await commit('bob', [stateWrite('bob', 2)]);
assert.equal(result.status, 200, 'partner must be able to control the joined room');
result = await call(statePath, {uid: 'eve'});
assert.equal(result.status, 403, 'outsider read must fail');
result = await commit('eve', [stateWrite('eve', 3)]);
assert.equal(result.status, 403, 'outsider state writes must fail');
console.log('PASS partner joins the room and outsider access is denied');

result = await commit('alice', [stateWrite('alice', 4)]);
assert.equal(result.status, 403, 'revision jumps must fail');
result = await commit('alice', [stateWrite('alice', 3, 'bad')]);
assert.equal(result.status, 403, 'invalid video IDs must fail');
result = await commit('alice', [stateWrite('alice', 3, 'dQw4w9WgXcQ', {extra: 'pollution'})]);
assert.equal(result.status, 403, 'unknown playback fields must fail');
result = await commit('alice', [stateWrite('mallory', 3)]);
assert.equal(result.status, 403, 'updatedBy must match the authenticated member');
console.log('PASS playback ordering, identity, and schema are validated');

const watchItem = (uid, id = 'M7lc1UVf-VE', overrides = {}) => ({
  update: {name: name(`couples/${cid}/watchlist/${id}`), fields: {
    videoId: string(id), title: string('API demo'), addedBy: string(uid),
    ...fields(overrides),
  }},
  updateTransforms: [{fieldPath: 'addedAt', setToServerValue: 'REQUEST_TIME'}],
});
result = await commit('alice', [watchItem('alice')]);
assert.equal(result.status, 200, result.text);
result = await call(`couples/${cid}/watchlist`, {uid: 'bob'});
assert.equal(result.status, 200, 'partner must be able to list the shared watchlist');
result = await call(`couples/${cid}/watchlist`, {uid: 'eve'});
assert.equal(result.status, 403, 'outsider watchlist reads must fail');
result = await commit('eve', [watchItem('eve', 'aqz-KE-bpKQ')]);
assert.equal(result.status, 403, 'outsider watchlist writes must fail');
result = await commit('bob', [watchItem('bob', 'aqz-KE-bpKQ')]);
assert.equal(result.status, 200, 'partner watchlist writes must succeed');
result = await commit('alice', [watchItem('alice', 'ysz5S6PUM-U', {title: 'x'.repeat(121)})]);
assert.equal(result.status, 403, 'oversized watchlist titles must fail');
result = await commit('alice', [watchItem('alice', 'jNQXAC9IVRw', {addedBy: 'bob'})]);
assert.equal(result.status, 403, 'watchlist authorship spoofing must fail');
result = await call(`couples/${cid}/watchlist/M7lc1UVf-VE`, {uid: 'alice', method: 'DELETE'});
assert.equal(result.status, 200, 'member watchlist deletes must succeed');
console.log('PASS watchlist CRUD is couple-scoped and schema validated');

let messageIndex = 0;
const messageWrite = (text, uid = 'alice', overrides = {}) => [
  {update: {name: name(`couples/${cid}/watchMessages/message-${messageIndex++}`), fields: {
    text: string(text), senderId: string(uid), ...fields(overrides),
  }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
  {update: {name: name(`couples/${cid}/watchPresence/${uid}`), fields: {
    uid: string(uid), connected: bool(true),
  }}, updateTransforms: [
    {fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'},
    {fieldPath: 'lastMessageAt', setToServerValue: 'REQUEST_TIME'},
  ]},
];
result = await commit('alice', messageWrite('hello'));
assert.equal(result.status, 200, result.text);
result = await commit('alice', messageWrite('too soon'));
assert.equal(result.status, 403, 'message cooldown must be enforced');
result = await commit('alice', messageWrite('x'.repeat(301)));
assert.equal(result.status, 403, 'oversized messages must fail');
result = await commit('eve', messageWrite('outsider', 'eve'));
assert.equal(result.status, 403, 'outsider messages must fail');
result = await commit('alice', messageWrite('spoofed', 'alice', {senderId: 'bob'}));
assert.equal(result.status, 403, 'message sender spoofing must fail');
console.log('PASS room chat membership, schema, and cooldown are enforced');

await new Promise((resolve) => setTimeout(resolve, 1100));
result = await commit('alice', messageWrite('after cooldown'));
assert.equal(result.status, 200, result.text);

let reactionIndex = 0;
const reactionWrite = (emoji, uid = 'alice', overrides = {}) => [
  {update: {name: name(`couples/${cid}/watchReactions/reaction-${reactionIndex++}`), fields: {
    emoji: string(emoji), senderId: string(uid), ...fields(overrides),
  }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
  {update: {name: name(`couples/${cid}/watchPresence/${uid}`), fields: {
    uid: string(uid), connected: bool(true),
  }}, updateTransforms: [
    {fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'},
    {fieldPath: 'lastReactionAt', setToServerValue: 'REQUEST_TIME'},
  ]},
];
result = await commit('alice', reactionWrite('❤️'));
assert.equal(result.status, 200, result.text);
result = await call(reactionsPath, {uid: 'bob'});
assert.equal(result.status, 200, 'the authorized partner must read reactions');
assert.equal(
  JSON.parse(result.text).documents?.[0]?.fields?.emoji?.stringValue,
  '❤️',
  'the partner must receive the created reaction',
);
result = await call(reactionsPath);
assert.equal(result.status, 403, 'unauthenticated reaction reads must fail');
result = await call(reactionsPath, {uid: 'charlie'});
assert.equal(result.status, 403, 'another couple member cannot read reactions');
result = await commit(null, reactionWrite('👏'));
assert.equal(result.status, 403, 'unauthenticated reaction writes must fail');
result = await commit('charlie', reactionWrite('👏', 'charlie'));
assert.equal(result.status, 403, 'another couple member cannot create reactions');
result = await commit('alice', reactionWrite('❤️', 'alice', {emoji: 42}));
assert.equal(result.status, 403, 'reaction emoji must have the expected string type');
result = await call(`${reactionsPath}/reaction-0`, {
  uid: 'alice',
  method: 'PATCH',
  body: {fields: {
    emoji: string('😂'),
    senderId: string('alice'),
    createdAt: stamp,
  }},
});
assert.equal(result.status, 403, 'reaction modifications must fail');
result = await call(`${reactionsPath}/reaction-0`, {
  uid: 'alice',
  method: 'DELETE',
});
assert.equal(result.status, 403, 'reaction deletion must fail');
result = await commit('alice', reactionWrite('🔥'));
assert.equal(result.status, 403, 'unsupported reactions must fail');
result = await commit('alice', reactionWrite('😂'));
assert.equal(result.status, 403, 'reaction cooldown must be enforced');
result = await commit('eve', reactionWrite('❤️', 'eve'));
assert.equal(result.status, 403, 'outsider reactions must fail');
result = await commit('bob', reactionWrite('😂', 'bob'));
assert.equal(result.status, 200, 'partner reactions must succeed');
result = await commit('bob', reactionWrite('😂', 'bob', {senderId: 'alice'}));
assert.equal(result.status, 403, 'reaction sender spoofing must fail');
console.log('PASS reaction membership, allowlist, schema, and cooldown are enforced');

result = await commit(null, [{update: {name: name(`couples/${cid}`), fields: {
  memberIds: {arrayValue: {values: [string('alice')]}},
  inviteCode: string('TESTCODE'), createdAt: stamp,
}}}], true);
assert.equal(result.status, 200, result.text);
result = await call(statePath, {uid: 'bob'});
assert.equal(result.status, 403, 'former partner room reads must fail');
result = await commit('bob', [stateWrite('bob', 3)]);
assert.equal(result.status, 403, 'former partner playback writes must fail');
result = await call(`couples/${cid}/watchlist`, {uid: 'bob'});
assert.equal(result.status, 403, 'former partner watchlist reads must fail');
result = await commit('bob', [watchItem('bob', 'M7lc1UVf-VE')]);
assert.equal(result.status, 403, 'former partner watchlist writes must fail');
result = await commit('bob', messageWrite('former partner', 'bob'));
assert.equal(result.status, 403, 'former partner messages must fail');
result = await commit('bob', reactionWrite('😂', 'bob'));
assert.equal(result.status, 403, 'former partner reactions must fail');
console.log('PASS former partner access is revoked across the room');
