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
await expectStatus('legacy client cannot save an unconfirmed anniversary', 403,
  anniversaryPath, put({relationshipStartDate: anniversary}));
await expectStatus('anniversary edits require confirmation metadata', 403,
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
await expectStatus('anniversary must not include seconds', 403,
  anniversaryPath, put({relationshipStartDate: {timestampValue: '2025-10-01T16:00:01Z'}}));
await expectStatus('anniversary must not include fractional seconds', 403,
  anniversaryPath, put({relationshipStartDate: {timestampValue: '2025-10-01T16:00:00.000000001Z'}}));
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
const pairCode = 'ABCDJKLM2345';
const expiresTomorrow = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
const createSpace = await fetch(`${root}:commit`, {
  method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(creator)}`},
  body: JSON.stringify({writes: [
    {update: {name: `projects/${project}/databases/(default)/documents/couples/new-space`, fields: {
      memberIds: {arrayValue: {values: [string(creator)]}}, inviteCode: string(pairCode),
      inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
    {update: {name: `projects/${project}/databases/(default)/documents/invites/${pairCode}`, fields: {
      coupleId: string('new-space'), createdBy: string(creator),
      expiresAt: {timestampValue: expiresTomorrow},
    }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
    {update: {name: `projects/${project}/databases/(default)/documents/users/${creator}`, fields: {
      name: string('Creator'), coupleId: string('new-space'),
    }}},
  ]}),
});
assert.equal(createSpace.status, 200, `Creating an initial space: ${await createSpace.text()}`);
console.log('PASS creating a space still works as one atomic batch');
await expectStatus('creator can retrieve the unused invitation', 200, `invites/${pairCode}`, {uid: creator});
await expectStatus('unpaired invitee can retrieve a bearer invitation', 200, `invites/${pairCode}`, {uid: 'eve'});
await expectStatus('unpaired invitee cannot read couple or anniversary data', 403, 'couples/new-space', {uid: 'eve'});
await expectStatus('stranger cannot read couple or anniversary data', 403, 'couples/new-space', {uid: 'stranger'});
await expectStatus('a paired account cannot drop its membership field', 403, `users/${creator}`, put({name: string('Creator')}, creator));
console.log('Firestore UI compatibility checks passed.');

// Free-plan deletion: only the recently authenticated owner may atomically
// leave, delete private/shared profile/location, and rotate the surviving invite.
const docName = (path) => `projects/${project}/databases/(default)/documents/${path}`;
const update = (path, fields) => ({update: {name: docName(path), fields}});
const remove = (path) => ({delete: docName(path)});
const legacyInviteCode = 'OLDPAIR1';
const rotatedInviteCode = 'ABCDJKLM2353';
const seedLegacyInvite = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: 'Bearer owner'},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/legacy-space'), fields: {
      memberIds: {arrayValue: {values: [string('legacy-owner')]}},
      inviteCode: string(legacyInviteCode), createdAt: stamp,
    }}},
    {update: {name: docName(`invites/${legacyInviteCode}`), fields: {
      coupleId: string('legacy-space'), createdBy: string('legacy-owner'),
    }}},
    {update: {name: docName('users/legacy-owner'), fields: {coupleId: string('legacy-space')}}},
  ]}),
});
assert.equal(seedLegacyInvite.status, 200, `Seed legacy invitation: ${await seedLegacyInvite.text()}`);
const rotateLegacyInvite = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token('legacy-owner')}`},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/legacy-space'), fields: {
      inviteCode: string(rotatedInviteCode), inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}, updateMask: {fieldPaths: ['inviteCode', 'inviteExpiresAt']}},
    remove(`invites/${legacyInviteCode}`),
    {update: {name: docName(`invites/${rotatedInviteCode}`), fields: {
      coupleId: string('legacy-space'), createdBy: string('legacy-owner'),
      expiresAt: {timestampValue: expiresTomorrow},
    }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
  ]}),
});
assert.equal(rotateLegacyInvite.status, 200, `Rotate legacy invitation: ${await rotateLegacyInvite.text()}`);
console.log('PASS solo owner can rotate an expired legacy invitation');
await expectStatus('legacy invite code is removed after rotation', 403,
  `invites/${legacyInviteCode}`, {uid: 'legacy-owner'});
const prematureRotation = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token('legacy-owner')}`},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/legacy-space'), fields: {
      inviteCode: string('ABCDJKLM2354'), inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}, updateMask: {fieldPaths: ['inviteCode', 'inviteExpiresAt']}},
    remove(`invites/${rotatedInviteCode}`),
    {update: {name: docName('invites/ABCDJKLM2354'), fields: {
      coupleId: string('legacy-space'), createdBy: string('legacy-owner'),
      expiresAt: {timestampValue: expiresTomorrow},
    }}, updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
  ]}),
});
assert.equal(prematureRotation.status, 403,
  `Active invitations must not be rotated early: ${await prematureRotation.text()}`);
console.log('PASS active invitation cannot be replaced early');
async function commitWrites(label, expected, writes, uid) {
  const response = await fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${token(uid)}`,
    },
    body: JSON.stringify({writes}),
  });
  assert.equal(response.status, expected, `${label}: ${await response.text()}`);
  console.log(`PASS ${label}`);
}
function joinWrites(cid, inviteCode, creatorUid, joinerUid) {
  return [
    {update: {name: docName(`couples/${cid}`), fields: {
      memberIds: {arrayValue: {values: [string(creatorUid), string(joinerUid)]}},
    }}, updateMask: {fieldPaths: ['memberIds']}},
    {update: {name: docName(`users/${joinerUid}`), fields: {coupleId: string(cid)}},
      updateMask: {fieldPaths: ['coupleId']}},
    remove(`invites/${inviteCode}`),
  ];
}

const successWrites = joinWrites('new-space', pairCode, creator, 'paired-user');
await commitWrites('paired member can atomically join an invitation', 200, successWrites, 'paired-user');
await expectStatus('paired member is linked to the shared space', 200, 'users/paired-user', {uid: 'paired-user'});
await expectStatus('invitation is single-use after pairing', 403, `invites/${pairCode}`, {uid: 'paired-user'});
await commitWrites('replayed invitation cannot pair a second user', 403,
  joinWrites('new-space', pairCode, creator, 'replay-user'), 'replay-user');
await commitWrites('user cannot link to a couple without consuming an invitation', 403, [
  {update: {name: docName('users/forged-user'), fields: {coupleId: string('new-space')}},
    updateMask: {fieldPaths: ['coupleId']}},
], 'forged-user');

const otherCode = 'ABCDJKLM2352';
const otherSpace = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: 'Bearer owner'},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/other-space'), fields: {
      memberIds: {arrayValue: {values: [string('other-owner')]}},
      inviteCode: string(otherCode), inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName(`invites/${otherCode}`), fields: {
      coupleId: string('other-space'), createdBy: string('other-owner'),
      createdAt: stamp, expiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName('users/other-owner'), fields: {coupleId: string('other-space')}}},
  ]}),
});
assert.equal(otherSpace.status, 200, `Seed second active invitation: ${await otherSpace.text()}`);
await commitWrites('already paired user cannot join a second couple', 403,
  joinWrites('other-space', otherCode, 'other-owner', 'paired-user'), 'paired-user');

const invalidCode = 'NOTACODE0000';
await expectStatus('invalid invitation code is not readable', 403, `invites/${invalidCode}`, {uid: 'eve'});
const expiredCode = 'ABCDJKLM2346';
const expiredAt = new Date(Date.now() - 60 * 60 * 1000).toISOString();
const seedExpired = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer owner`},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/expired-space'), fields: {
      memberIds: {arrayValue: {values: [string('expired-owner')]}},
      inviteCode: string(expiredCode), inviteExpiresAt: {timestampValue: expiredAt},
    }}},
    {update: {name: docName(`invites/${expiredCode}`), fields: {
      coupleId: string('expired-space'), createdBy: string('expired-owner'),
      createdAt: {timestampValue: new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString()},
      expiresAt: {timestampValue: expiredAt},
    }}},
    {update: {name: docName('users/expired-owner'), fields: {coupleId: string('expired-space')}}},
  ]}),
});
assert.equal(seedExpired.status, 200, `Seed expired invitation: ${await seedExpired.text()}`);
await commitWrites('expired invitation cannot be consumed', 403,
  joinWrites('expired-space', expiredCode, 'expired-owner', 'expired-joiner'), 'expired-joiner');
await expectStatus('expired invitation cannot be read', 403, `invites/${expiredCode}`, {uid: 'expired-joiner'});

const selfCode = 'ABCDJKLM2347';
const seedSelf = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer owner`},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/self-space'), fields: {
      memberIds: {arrayValue: {values: [string('self-owner')]}},
      inviteCode: string(selfCode), inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName(`invites/${selfCode}`), fields: {
      coupleId: string('self-space'), createdBy: string('self-owner'),
      createdAt: stamp, expiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName('users/self-owner'), fields: {coupleId: string('self-space')}}},
  ]}),
});
assert.equal(seedSelf.status, 200, `Seed self invitation: ${await seedSelf.text()}`);
await commitWrites('invitation owner cannot join their own space', 403,
  joinWrites('self-space', selfCode, 'self-owner', 'self-owner'), 'self-owner');

const seedRacingSpace = await fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer owner`},
  body: JSON.stringify({writes: [
    {update: {name: docName('couples/race-space'), fields: {
      memberIds: {arrayValue: {values: [string('race-owner')]}},
      inviteCode: string('ABCDJKLM2348'), inviteExpiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName('invites/ABCDJKLM2348'), fields: {
      coupleId: string('race-space'), createdBy: string('race-owner'),
      createdAt: stamp, expiresAt: {timestampValue: expiresTomorrow},
    }}},
    {update: {name: docName('users/race-owner'), fields: {coupleId: string('race-space')}}},
  ]}),
});
assert.equal(seedRacingSpace.status, 200, `Seed concurrent invitation: ${await seedRacingSpace.text()}`);
const concurrentAttempts = [
  {uid: 'racer-one', writes: joinWrites('race-space', 'ABCDJKLM2348', 'race-owner', 'racer-one')},
  {uid: 'racer-two', writes: joinWrites('race-space', 'ABCDJKLM2348', 'race-owner', 'racer-two')},
];
const sendConcurrentJoin = ({uid, writes}) => fetch(`${root}:commit`, {
  method: 'POST',
  headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(uid)}`},
  body: JSON.stringify({writes}),
});
const concurrentResults = await Promise.all(concurrentAttempts.map(sendConcurrentJoin));
const settledConcurrentResults = await Promise.all(concurrentResults.map(async (response, index) =>
  response.status === 409 ? sendConcurrentJoin(concurrentAttempts[index]) : response));
assert.deepEqual(settledConcurrentResults.map(({status}) => status).sort(), [200, 403],
  `Concurrent joins must have exactly one winner: ${await Promise.all(settledConcurrentResults.map(r => r.text()))}`);
console.log('PASS concurrent invitation joins have exactly one winner');

const delCouple = {
  memberIds: {arrayValue: {values: [string('del-a'), string('del-b')]}},
  inviteCode: string('OLDDELAA'), inviteExpiresAt: {timestampValue: expiresTomorrow},
  createdAt: stamp, relationshipStartDate: anniversary,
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
const nextDeletionCode = 'ABCDJKLM2349';
const deletionWrites = [
  update('couples/delete-test', {...delCouple,
    memberIds: {arrayValue: {values: [string('del-b')]}},
    inviteCode: string(nextDeletionCode), inviteExpiresAt: {timestampValue: expiresTomorrow}}),
  remove('users/del-a'), remove('couples/delete-test/profiles/del-a'),
  remove('couples/delete-test/locations/del-a'), remove('invites/OLDDELAA'),
  {...update(`invites/${nextDeletionCode}`, {
    coupleId: string('delete-test'), createdBy: string('del-b'),
    expiresAt: {timestampValue: expiresTomorrow},
  }), updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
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
await expectStatus('partner owns a fresh invitation', 200, `invites/${nextDeletionCode}`, {uid: 'del-b'});
await expectStatus('unpaired former member can read the bearer invitation', 200,
  `invites/${nextDeletionCode}`, {uid: 'del-a'});
await deletionCheck('private cleanup can be retried after an Auth network failure', 200, [remove('users/del-a')]);
console.log('Free-plan account deletion checks passed.');
for (const [path, fields] of Object.entries({
  'users/solo': {coupleId: string('solo-space')},
  'couples/solo-space': {memberIds: {arrayValue: {values: [string('solo')]}}, inviteCode: string('SOLOCODE'), createdAt: stamp},
  'users/unpaired': {name: string('Unpaired')},
})) await expectStatus(`seed ${path}`, 200, path, {admin: true, method: 'PATCH', body: {fields}});
await deletionCheck('last member can leave even with missing invite and contacts', 200, [
  update('couples/solo-space', {memberIds: {arrayValue: {values: []}}, inviteCode: string('SOLOCODE'), createdAt: stamp}),
  remove('users/solo'),
  remove('couples/solo-space/profiles/solo'), remove('couples/solo-space/locations/solo'),
], 'solo');
await deletionCheck('unpaired account can delete its own profile', 200, [remove('users/unpaired')], 'unpaired');

// V2 security checks use this same disposable emulator and real Rules evaluation.
async function v2Write(label, expected, path, fields, uid = 'alice', serverFields = []) {
  const response = await fetch(`${root}:commit`, {
    method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token(uid)}`},
    body: JSON.stringify({writes: [{
      update: {name: docName(path), fields},
      updateMask: {fieldPaths: Object.keys(fields)},
      updateTransforms: serverFields.map(fieldPath => ({fieldPath, setToServerValue: 'REQUEST_TIME'})),
    }]}),
  });
  assert.equal(response.status, expected, `${label}: ${await response.text()}`);
  console.log(`PASS ${label}`);
}
const bool = value => ({booleanValue: value});
const map = fields => ({mapValue: {fields}});
const confirmed = {relationshipStartDate: anniversary, anniversaryConfirmed: bool(true), anniversaryUpdatedBy: string('alice')};
await v2Write('member sets anniversary on an existing couple document', 200, 'couples/ui-test', confirmed, 'alice', ['anniversaryUpdatedAt']);
for (const uid of ['alice', 'bob']) {
  const response = await request('couples/ui-test', {uid});
  assert.equal(response.status, 200, `${uid} can read the saved anniversary`);
  assert.equal(response.result.fields.relationshipStartDate.timestampValue, anniversary.timestampValue);
  assert.equal(response.result.fields.anniversaryConfirmed.booleanValue, true);
  assert.equal(typeof response.result.fields.anniversaryUpdatedAt.timestampValue, 'string');
  assert.equal(response.result.fields.anniversaryUpdatedBy.stringValue, 'alice');
  console.log(`PASS ${uid} can read all saved anniversary fields`);
}
await expectStatus('unrelated user cannot read the shared anniversary', 403, 'couples/ui-test', {uid: 'eve'});
await expectStatus('unpaired account cannot read another couple anniversary', 403, 'couples/ui-test', {uid: 'unpaired'});
await expectStatus('member of another couple cannot read anniversary', 403, 'couples/ui-test', {uid: 'space-creator'});
await v2Write('unpaired account cannot update another couple anniversary', 403, 'couples/ui-test', confirmed, 'unpaired', ['anniversaryUpdatedAt']);
await v2Write('member of another couple cannot update anniversary', 403, 'couples/ui-test', {
  ...confirmed, anniversaryUpdatedBy: string('space-creator'),
}, 'space-creator', ['anniversaryUpdatedAt']);
await expectStatus('seed solo anniversary test space', 200, 'couples/anniversary-solo', {
  admin: true, method: 'PATCH', body: {fields: {
    memberIds: {arrayValue: {values: [string('solo-anniversary-user')]}},
    inviteCode: string('LEGACYCODE'), createdAt: stamp,
  }},
});
await v2Write('solo couple member cannot set a shared anniversary', 403, 'couples/anniversary-solo', {
  ...confirmed, anniversaryUpdatedBy: string('solo-anniversary-user'),
}, 'solo-anniversary-user', ['anniversaryUpdatedAt']);
await v2Write('partner edits shared anniversary', 200, 'couples/ui-test', {...confirmed, anniversaryUpdatedBy: string('bob')}, 'bob', ['anniversaryUpdatedAt']);
for (const uid of ['alice', 'bob']) {
  const response = await request('couples/ui-test', {uid});
  assert.equal(response.status, 200, `${uid} can read the partner's anniversary edit`);
  assert.equal(response.result.fields.anniversaryConfirmed.booleanValue, true);
  assert.equal(typeof response.result.fields.anniversaryUpdatedAt.timestampValue, 'string');
  assert.equal(response.result.fields.anniversaryUpdatedBy.stringValue, 'bob');
  console.log(`PASS ${uid} can read partner-edited anniversary metadata`);
}
await v2Write('anniversary actor cannot be spoofed', 403, 'couples/ui-test', confirmed, 'bob', ['anniversaryUpdatedAt']);
await v2Write('outsider cannot confirm anniversary', 403, 'couples/ui-test', confirmed, 'eve', ['anniversaryUpdatedAt']);
await v2Write('confirmed anniversary rejects future dates', 403, 'couples/ui-test', {...confirmed, relationshipStartDate: {timestampValue: '2099-01-01T16:00:00Z'}}, 'alice', ['anniversaryUpdatedAt']);
await v2Write('confirmation cannot be reset', 403, 'couples/ui-test', {...confirmed, anniversaryConfirmed: bool(false)}, 'alice', ['anniversaryUpdatedAt']);
const heart = String.fromCodePoint(0x2764, 0xfe0f), laugh = String.fromCodePoint(0x1f602);
await v2Write('own reaction can be added to partner message', 200, 'couples/ui-test/messages/text', {reactions: map({bob: string(heart)})}, 'bob');
await v2Write('concurrent partner reaction is preserved', 200, 'couples/ui-test/messages/text', {reactions: map({bob: string(heart), alice: string(laugh)})});
await v2Write('cannot change another member reaction', 403, 'couples/ui-test/messages/text', {reactions: map({bob: string(laugh), alice: string(laugh)})});
await v2Write('cannot delete another member reaction', 403, 'couples/ui-test/messages/text', {reactions: map({alice: string(laugh)})});
await v2Write('own reaction can be removed', 200, 'couples/ui-test/messages/text', {reactions: map({bob: string(heart)})});
for (const emoji of ['❤️', '😂', '😮', '😢', '👍']) {
  await v2Write(`supported reaction ${emoji} accepted`, 200, 'couples/ui-test/messages/text', {
    reactions: map({bob: string(heart), alice: string(emoji)}),
  });
}
await v2Write('unsupported reaction rejected', 403, 'couples/ui-test/messages/text', {
  reactions: map({bob: string(heart), alice: string('🙏')}),
});
await v2Write('reaction cannot rewrite message content', 403, 'couples/ui-test/messages/text', {text: string('modified'), reactions: map({bob: string(heart), alice: string(laugh)})});
await v2Write('outsider reaction denied', 403, 'couples/ui-test/messages/text', {reactions: map({eve: string(laugh)})}, 'eve');
const original = await request('couples/ui-test/messages/text', {uid: 'alice'});
const readFields = {messageId: string('text'), readAt: original.result.fields.createdAt};
await v2Write('own read cursor can be saved', 200, 'couples/ui-test/reads/alice', readFields, 'alice', ['updatedAt']);
await v2Write('partner cannot forge read cursor', 403, 'couples/ui-test/reads/alice', readFields, 'bob', ['updatedAt']);
await v2Write('outsider cannot read receipts', 403, 'couples/ui-test/reads/eve', readFields, 'eve', ['updatedAt']);
await v2Write('read cursor must reference original timestamp', 403, 'couples/ui-test/reads/alice', {...readFields, readAt: stamp}, 'alice', ['updatedAt']);
await v2Write('read cursor cannot invent a message', 403, 'couples/ui-test/reads/alice', {...readFields, messageId: string('missing')}, 'alice', ['updatedAt']);
const reply = map({messageId: string('text'), senderId: string('alice'), senderName: string('Alice'), type: string('text'), preview: string('Hello')});
await commit('text reply sends with compact metadata', 200, 'couples/ui-test/messages/reply', {...textMessage, senderId: string('bob'), reply}, 'bob', 'createdAt');
const badReply = {...reply.mapValue.fields, senderId: string('eve')};
await commit('reply cannot spoof original sender', 403, 'couples/ui-test/messages/fake-reply', {...textMessage, reply: map(badReply)}, 'alice', 'createdAt');
await commit('reply preview is bounded', 403, 'couples/ui-test/messages/huge-reply', {...textMessage, reply: map({...reply.mapValue.fields, preview: string('x'.repeat(321))})}, 'alice', 'createdAt');
await expectStatus('private notification tokens remain owner-only', 403, 'users/alice', {uid: 'bob'});
await expectStatus('unauthenticated messages stay private', 403, 'couples/ui-test/messages/text');
await expectStatus('authorized partner can read shared messages', 200,
  'couples/ui-test/messages/text', {uid: 'bob'});
await expectStatus('unauthorized account cannot read shared messages', 403,
  'couples/ui-test/messages/text', {uid: 'eve'});
await expectStatus('former partner cannot read shared messages', 403,
  'couples/ui-test/messages/text', {uid: 'former'});
await commit('former partner cannot create shared messages', 403,
  'couples/ui-test/messages/former-write', {...textMessage, senderId: string('former')},
  'former', 'createdAt');

await v2Write('owner can save all supported private profile fields', 200, 'users/alice', {
  name: string('Alice'), email: string('alice@example.com'),
  photoUrl: string('https://example.com/alice.jpg'), phone: string('+63 917 123 4567'),
  videoCallUrl: string('https://meet.google.com/example'),
  fcmTokens: {arrayValue: {values: [string('valid-device-token')]}},
  notificationPreferences: map({'New Messages': bool(true), 'Message Previews': bool(false)}),
}, 'alice', ['updatedAt', 'notificationUpdatedAt']);
await v2Write('unknown private profile fields are rejected', 403, 'users/alice', {
  isAdmin: bool(true),
}, 'alice');
await v2Write('private profile field types are enforced', 403, 'users/alice', {
  email: bool(true),
}, 'alice');
await v2Write('notification preference keys are allowlisted', 403, 'users/alice', {
  notificationPreferences: map({'Admin Alerts': bool(true)}),
}, 'alice');
await v2Write('push token count is bounded', 403, 'users/alice', {
  fcmTokens: {arrayValue: {values: Array.from({length: 21}, (_, index) => string(`token-${index}`))}},
}, 'alice');
console.log('V2 chat, anniversary and token security checks passed.');

// Account departure leaves historical messages intact. A new partner must be
// able to add their own reaction without removing the departed user's history.
await expectStatus('seed historical departed-member reactions', 200, 'couples/ui-test/messages/repaired', {
  admin: true, method: 'PATCH', body: {fields: {
    ...textMessage, createdAt: stamp,
    reactions: map({former: string(heart), bob: string(laugh)}),
  }},
});
await v2Write('re-paired member can react while keeping historical reactions', 200,
  'couples/ui-test/messages/repaired', {reactions: map({former: string(heart), bob: string(laugh), alice: string(heart)})});
await v2Write('former member cannot edit retained reaction', 403,
  'couples/ui-test/messages/repaired', {reactions: map({former: string(laugh), bob: string(laugh), alice: string(heart)})}, 'former');
await v2Write('current member cannot remove former member reaction', 403,
  'couples/ui-test/messages/repaired', {reactions: map({bob: string(laugh), alice: string(heart)})});
console.log('Retained reaction history remains compatible with account departure.');

const notificationId = 'a'.repeat(64);
const notificationPath = `users/alice/notifications/${notificationId}`;
await expectStatus('seed server notification record', 200, notificationPath, {
  admin: true,
  method: 'PATCH',
  body: {fields: {
    title: string('Partner'),
    body: string('A private update'),
    type: string('messages'),
    coupleId: string('ui-test'),
    eventId: string('ui-test/messages/text'),
    createdAt: stamp,
    readAt: {nullValue: null},
    deliveryState: string('sent'),
  }},
});
await expectStatus('notification owner can read their record', 200, notificationPath, {uid: 'alice'});
await expectStatus('paired partner cannot read another user notification record', 403, notificationPath, {uid: 'bob'});
await expectStatus('unpaired user cannot read another user notification record', 403, notificationPath, {uid: 'unpaired'});
await v2Write('owner can mark notification read', 200, notificationPath, {}, 'alice', ['readAt']);
await v2Write('owner cannot modify notification content', 403, notificationPath, {
  body: string('changed'),
}, 'alice');
await v2Write('owner cannot change an already-read notification', 403, notificationPath, {}, 'alice', ['readAt']);
await v2Write('client cannot create notification records', 403, `users/alice/notifications/${'b'.repeat(64)}`, {
  title: string('Forged'),
  body: string('Forged'),
  readAt: {nullValue: null},
}, 'alice');
await expectStatus('client cannot delete notification records', 403, notificationPath, {
  uid: 'alice',
  method: 'DELETE',
});
console.log('Notification owner and read-marker rules checks passed.');
