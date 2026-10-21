import assert from 'node:assert/strict';

// Run only against a disposable emulator, never the production database.
const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Set FIRESTORE_EMULATOR_HOST to a local Firestore emulator.');
const project = 'demo-ourly-ui';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const stamp = { timestampValue: '2026-10-20T00:00:00Z' };
const string = (value) => ({ stringValue: value });
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid, authAge = 0) => `${encode({ alg: 'none', typ: 'JWT' })}.${encode({
  sub: uid, user_id: uid, aud: project,
  iss: `https://securetoken.google.com/${project}`,
  iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 3600,
  auth_time: Math.floor(Date.now() / 1000) - authAge,
  firebase: { sign_in_provider: 'password', identities: {} },
})}.`;

async function request(path, { uid, admin = false, method = 'GET', body } = {}) {
  const response = await fetch(`${root}/${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(admin || uid ? { Authorization: `Bearer ${admin ? 'owner' : token(uid)}` } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const result = await response.json();
  return { status: response.status, result };
}

async function expectStatus(label, expected, path, options) {
  const response = await request(path, options);
  assert.equal(response.status, expected, `${label}: ${JSON.stringify(response.result)}`);
  console.log(`PASS ${label}`);
}

const content = (extra = {}) => ({
  title: string('Our day'), body: string('A little something for us'),
  authorId: string('alice'), createdAt: stamp, updatedAt: stamp, ...extra,
});
const put = (fields, uid = 'alice') => ({ method: 'PATCH', uid, body: { fields } });
await expectStatus('seed shared couple', 200, 'couples/ui-test', {
  admin: true, method: 'PATCH', body: { fields: {
    memberIds: { arrayValue: { values: [string('alice'), string('bob')] } },
    inviteCode: string('TESTCODE'), createdAt: stamp,
  } },
});
await expectStatus('non-members cannot read couple metadata', 403, 'couples/ui-test', {uid: 'eve'});
await expectStatus('members can read their couple metadata', 200, 'couples/ui-test', {uid: 'alice'});
const anniversary = {timestampValue: '2025-10-01T16:00:00Z'};
const anniversaryPath = 'couples/ui-test?updateMask.fieldPaths=relationshipStartDate';
await expectStatus('member can save anniversary without changing shared data', 200,
  anniversaryPath, put({relationshipStartDate: anniversary}));
await expectStatus('partner can update the shared anniversary', 200,
  anniversaryPath, put({relationshipStartDate: anniversary}, 'bob'));
await expectStatus('outsider cannot change anniversary', 403,
  anniversaryPath, put({relationshipStartDate: anniversary}, 'eve'));
await expectStatus('signed-out user cannot change anniversary', 403,
  anniversaryPath, put({relationshipStartDate: anniversary}, null));
await expectStatus('future anniversary denied', 403,
  anniversaryPath, put({relationshipStartDate: {timestampValue: '2099-10-01T16:00:00Z'}}));
await expectStatus('anniversary must be a timestamp', 403,
  anniversaryPath, put({relationshipStartDate: string('2025-10-02')}));
await expectStatus('anniversary must represent Manila midnight', 403,
  anniversaryPath, put({relationshipStartDate: {timestampValue: '2025-10-02T00:00:00Z'}}));
await expectStatus('anniversary cannot be removed', 403, anniversaryPath, put({}));
await expectStatus('anniversary cannot modify membership', 403,
  'couples/ui-test?updateMask.fieldPaths=relationshipStartDate&updateMask.fieldPaths=memberIds',
  put({relationshipStartDate: anniversary, memberIds: {arrayValue: {values: [string('alice'), string('eve')]}}}));
await expectStatus('membership cannot be changed directly by a client', 403, 'couples/ui-test', put({
  memberIds: {arrayValue: {values: [string('alice'), string('eve')]}},
  inviteCode: string('TESTCODE'), createdAt: stamp,
}, 'eve'));
await expectStatus('legacy note remains supported', 200,
  'couples/ui-test/notes/legacy', put(content()));
await expectStatus('new note category saves', 200,
  'couples/ui-test/notes/goals', put(content({ category: string('Ideas') })));
await expectStatus('plan category and time save', 200,
  'couples/ui-test/plans/dinner', put(content({
    category: string('Personal'), time: string('7:00 PM'), date: stamp,
  })));
await expectStatus('memory with existing upload URL saves', 200,
  'couples/ui-test/memories/trip', put(content({
    photoUrl: string('https://res.cloudinary.com/example/trip.jpg'), date: stamp,
  })));
await expectStatus('partner can edit without changing authorship', 200,
  'couples/ui-test/notes/goals', put(content({
    title: string('Our updated goals'), category: string('Ideas'),
  }), 'bob'));
await expectStatus('authorship cannot be reassigned', 403,
  'couples/ui-test/notes/goals', put(content({ authorId: string('bob') }), 'bob'));
await expectStatus('creation date stays immutable', 403,
  'couples/ui-test/notes/goals', put(content({
    createdAt: { timestampValue: '2026-10-21T00:00:00Z' },
  })));
await expectStatus('unknown category denied', 403,
  'couples/ui-test/notes/invalid-category', put(content({ category: string('Admin') })));
await expectStatus('time must be a bounded string', 403,
  'couples/ui-test/plans/invalid-time', put(content({ time: { integerValue: '7' } })));
await expectStatus('category cannot cross collection types', 403,
  'couples/ui-test/notes/wrong-category', put(content({ category: string('Class') })));
await expectStatus('unknown content fields denied', 403,
  'couples/ui-test/notes/extra-field', put(content({ public: { booleanValue: true } })));
await expectStatus('required fields cannot be omitted', 403,
  'couples/ui-test/notes/incomplete', put({ title: string('Incomplete') }));
await expectStatus('outsider cannot create shared content', 403,
  'couples/ui-test/notes/outsider', put(content({ authorId: string('eve') }), 'eve'));
await expectStatus('outsider cannot read shared content', 403,
  'couples/ui-test/notes/goals', { uid: 'eve' });
await expectStatus('signed-out user cannot read shared content', 403,
  'couples/ui-test/notes/goals');
for (const kind of ['plans', 'notes', 'memories']) {
  await expectStatus(`${kind} preview query works for a member`, 200,
    'couples/ui-test:runQuery', {
      uid: 'bob', method: 'POST', body: { structuredQuery: {
        from: [{ collectionId: kind }],
        orderBy: [{ field: { fieldPath: 'createdAt' }, direction: 'DESCENDING' }],
        limit: 6,
      } },
    });
}

// Commit transforms make updatedAt/createdAt equal to request.time, as they
// are in the app. Fixed timestamps cannot test these owner/freshness checks.
async function commit(label, expected, path, fields, uid = 'alice', timeField = 'updatedAt') {
  const response = await fetch(`${root}:commit`, {
    method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(uid)}`},
    body: JSON.stringify({writes: [{
      update: {name: `projects/${project}/databases/(default)/documents/${path}`, fields},
      updateTransforms: [{fieldPath: timeField, setToServerValue: 'REQUEST_TIME'}],
    }]}),
  });
  const data = await response.json();
  assert.equal(response.status, expected, `${label}: ${JSON.stringify(data)}`);
  console.log(`PASS ${label}`);
}
const sharedProfile = {
  uid: string('alice'), name: string('Alice'), photoUrl: string('https://example.com/avatar.jpg'),
  phone: string('+639171234567'), videoCallUrl: string('https://meet.google.com/abc-defg-hij'),
};
await commit('owner can publish their shared profile', 200, 'couples/ui-test/profiles/alice', sharedProfile);
await expectStatus('partner can read the shared profile', 200, 'couples/ui-test/profiles/alice', {uid: 'bob'});
await expectStatus('outsider cannot read the shared profile', 403, 'couples/ui-test/profiles/alice', {uid: 'eve'});
await commit('partner cannot overwrite the owner profile', 403, 'couples/ui-test/profiles/alice', sharedProfile, 'bob');
await commit('private email cannot enter a shared profile', 403, 'couples/ui-test/profiles/alice', {...sharedProfile, email: string('private@example.com')});
await commit('shared contacts cannot use executable URL schemes', 403, 'couples/ui-test/profiles/alice', {...sharedProfile, videoCallUrl: string('javascript:alert(1)')});
await expectStatus('seed private owner account', 200, 'users/alice', {
  admin: true, method: 'PATCH', body: {fields: {name: string('Alice'), email: string('private@example.com')}},
});
await expectStatus('partner still cannot read private account data', 403, 'users/alice', {uid: 'bob'});

const activeLocation = {
  uid: string('alice'), sharing: {booleanValue: true},
  latitude: {doubleValue: 14.5995}, longitude: {doubleValue: 120.9842}, accuracy: {doubleValue: 12},
  capturedAt: {timestampValue: new Date().toISOString()},
};
await commit('owner can share a fresh location', 200, 'couples/ui-test/locations/alice', activeLocation);
await expectStatus('partner can read the shared location', 200, 'couples/ui-test/locations/alice', {uid: 'bob'});
await expectStatus('outsider cannot read location', 403, 'couples/ui-test/locations/alice', {uid: 'eve'});
await commit('partner cannot overwrite another location', 403, 'couples/ui-test/locations/alice', activeLocation, 'bob');
await commit('owner IDs cannot be spoofed', 403, 'couples/ui-test/locations/alice', {...activeLocation, uid: string('bob')});
await commit('invalid coordinates are denied', 403, 'couples/ui-test/locations/alice', {...activeLocation, latitude: {doubleValue: 91}});
await commit('stale captured coordinates are denied', 403, 'couples/ui-test/locations/alice', {
  ...activeLocation, capturedAt: {timestampValue: new Date(Date.now() - 120000).toISOString()},
});
await commit('unexpected location fields are denied', 403, 'couples/ui-test/locations/alice', {...activeLocation, extra: string('not allowed')});
await commit('turning sharing off must remove coordinates', 403, 'couples/ui-test/locations/alice', {...activeLocation, sharing: {booleanValue: false}});
await commit('stopping removes stored coordinates', 200, 'couples/ui-test/locations/alice', {uid: string('alice'), sharing: {booleanValue: false}});
const stopped = await request('couples/ui-test/locations/alice', {uid: 'bob'});
assert(!('latitude' in stopped.result.fields) && !('longitude' in stopped.result.fields));

const textMessage = {text: string('Hello love'), senderId: string('alice')};
await commit('legacy text messages still send', 200, 'couples/ui-test/messages/text', textMessage, 'alice', 'createdAt');
await commit('photo attachments send', 200, 'couples/ui-test/messages/photo', {
  ...textMessage, type: string('image'), mediaUrl: string('https://res.cloudinary.com/b8nacntv/image/upload/photo.jpg'),
}, 'alice', 'createdAt');
await commit('voice notes send without requiring a caption', 200, 'couples/ui-test/messages/voice', {
  ...textMessage, text: string(''), type: string('audio'), mediaUrl: string('https://res.cloudinary.com/b8nacntv/video/upload/voice.m4a'),
}, 'alice', 'createdAt');
await commit('untrusted attachment URLs are denied', 403, 'couples/ui-test/messages/unsafe', {
  ...textMessage, type: string('video'), mediaUrl: string('https://example.com/untrusted.mp4'),
}, 'alice', 'createdAt');
await commit('empty messages are denied', 403, 'couples/ui-test/messages/empty', {...textMessage, text: string('')}, 'alice', 'createdAt');
await commit('message sender spoofing is denied', 403, 'couples/ui-test/messages/spoof', textMessage, 'bob', 'createdAt');
await expectStatus('video memory saves', 200, 'couples/ui-test/memories/video', put(content({
  videoUrl: string('https://res.cloudinary.com/b8nacntv/video/upload/trip.mp4'),
})));
await expectStatus('plan reminder time saves', 200, 'couples/ui-test/plans/reminder', put(content({remindAt: stamp})));

const creator = 'space-creator';
const createSpace = await fetch(`${root}:commit`, {
  method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(creator)}`},
  body: JSON.stringify({writes: [
    {update: {name: `projects/${project}/databases/(default)/documents/couples/new-space`, fields: {
      memberIds: {arrayValue: {values: [string(creator)]}}, inviteCode: string('NEWSPACE'),
    }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
    {update: {name: `projects/${project}/databases/(default)/documents/invites/NEWSPACE`, fields: {
      coupleId: string('new-space'), createdBy: string(creator),
    }}},
    {update: {name: `projects/${project}/databases/(default)/documents/users/${creator}`, fields: {
      name: string('Creator'), coupleId: string('new-space'),
    }}},
  ]}),
});
assert.equal(createSpace.status, 200, `Creating an initial space: ${await createSpace.text()}`);
console.log('PASS creating a space still works as one atomic batch');
await expectStatus('creator can retrieve the unused invitation', 200, 'invites/NEWSPACE', {uid: creator});
await expectStatus('non-creator cannot inspect invitation records', 403, 'invites/NEWSPACE', {uid: 'eve'});
await expectStatus('a paired account cannot drop its membership field', 403, `users/${creator}`, put({name: string('Creator')}, creator));
console.log('Firestore UI compatibility checks passed.');

// Free-plan deletion: only the recently authenticated owner may atomically
// leave, delete private/shared profile/location, and rotate the surviving invite.
const docName = (path) => `projects/${project}/databases/(default)/documents/${path}`;
const update = (path, fields) => ({update: {name: docName(path), fields}});
const remove = (path) => ({delete: docName(path)});
const delCouple = {
  memberIds: {arrayValue: {values: [string('del-a'), string('del-b')]}},
  inviteCode: string('OLDDELAA'), createdAt: stamp, relationshipStartDate: anniversary,
};
for (const [path, fields] of Object.entries({
  'users/del-a': {coupleId: string('delete-test'), name: string('A')},
  'users/del-b': {coupleId: string('delete-test'), name: string('B')},
  'couples/delete-test': delCouple,
  'couples/delete-test/profiles/del-a': {...sharedProfile, uid: string('del-a')},
  'couples/delete-test/locations/del-a': {uid: string('del-a')},
  'couples/delete-test/notes/keep': content({authorId: string('del-a')}),
  'invites/OLDDELAA': {coupleId: string('delete-test'), createdBy: string('del-a')},
})) await expectStatus(`seed deletion ${path}`, 200, path, {admin: true, method: 'PATCH', body: {fields}});
const deletionWrites = [
  update('couples/delete-test', {...delCouple,
    memberIds: {arrayValue: {values: [string('del-b')]}}, inviteCode: string('NEWDELBB')}),
  remove('users/del-a'), remove('couples/delete-test/profiles/del-a'),
  remove('couples/delete-test/locations/del-a'), remove('invites/OLDDELAA'),
  update('invites/NEWDELBB', {coupleId: string('delete-test'), createdBy: string('del-b')}),
];
async function deletionCheck(label, expected, writes, uid = 'del-a', authAge = 0) {
  const response = await fetch(`${root}:commit`, {
    method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(uid, authAge)}`},
    body: JSON.stringify({writes}),
  });
  assert.equal(response.status, expected, `${label}: ${await response.text()}`);
  console.log(`PASS ${label}`);
}
await deletionCheck('deletion requires recent reauthentication', 403, deletionWrites, 'del-a', 600);
await deletionCheck('partner cannot delete another account', 403, deletionWrites, 'del-b');
await deletionCheck('outsider cannot delete an account', 403, deletionWrites, 'eve');
await deletionCheck('private deletion cannot leave membership behind', 403, [remove('users/del-a')]);
await deletionCheck('deletion must remove the shared profile', 403, deletionWrites.filter(w => w.delete !== docName('couples/delete-test/profiles/del-a')));
await deletionCheck('deletion must remove shared location', 403, deletionWrites.filter(w => w.delete !== docName('couples/delete-test/locations/del-a')));
await deletionCheck('deletion must revoke the old invitation', 403, deletionWrites.filter(w => w.delete !== docName('invites/OLDDELAA')));
await deletionCheck('deletion cannot remove the partner', 403, deletionWrites.map(w => w.update?.name === docName('couples/delete-test') ? update('couples/delete-test', {...delCouple, memberIds: {arrayValue: {values: []}}}) : w));
await deletionCheck('deletion cannot alter anniversary', 403, deletionWrites.map(w => w.update?.name === docName('couples/delete-test') ? {...w, update: {...w.update, fields: {...w.update.fields, relationshipStartDate: stamp}}} : w));
await deletionCheck('owner can delete account data atomically on the free plan', 200, deletionWrites);
await expectStatus('partner retains shared notes', 200, 'couples/delete-test/notes/keep', {uid: 'del-b'});
await expectStatus('deleted member loses shared access', 403, 'couples/delete-test/notes/keep', {uid: 'del-a'});
await expectStatus('partner owns a fresh invitation', 200, 'invites/NEWDELBB', {uid: 'del-b'});
await expectStatus('deleted member cannot read new invitation', 403, 'invites/NEWDELBB', {uid: 'del-a'});
await deletionCheck('private cleanup can be retried after an Auth network failure', 200, [remove('users/del-a')]);
console.log('Free-plan account deletion checks passed.');
for (const [path, fields] of Object.entries({
  'users/solo': {coupleId: string('solo-space')},
  'couples/solo-space': {memberIds: {arrayValue: {values: [string('solo')]}}, inviteCode: string('SOLOCODE'), createdAt: stamp},
  'users/unpaired': {name: string('Unpaired')},
})) await expectStatus(`seed ${path}`, 200, path, {admin: true, method: 'PATCH', body: {fields}});
await deletionCheck('last member can leave even with missing invite and contacts', 200, [
  update('couples/solo-space', {memberIds: {arrayValue: {values: []}}, inviteCode: string('SOLOCODE'), createdAt: stamp}),
  remove('users/solo'), remove('invites/SOLOCODE'),
  remove('couples/solo-space/profiles/solo'), remove('couples/solo-space/locations/solo'),
], 'solo');
await deletionCheck('unpaired account can delete its own profile', 200, [remove('users/unpaired')], 'unpaired');
