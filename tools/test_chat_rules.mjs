import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(
  host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Set FIRESTORE_EMULATOR_HOST to a local Firestore emulator.',
);

const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) =>
  Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => {
  const now = Math.floor(Date.now() / 1000);
  return `${encode({ alg: 'none', typ: 'JWT' })}.${encode({
    sub: uid,
    user_id: uid,
    aud: project,
    iss: `https://securetoken.google.com/${project}`,
    iat: now,
    exp: now + 3600,
    auth_time: now,
    firebase: { sign_in_provider: 'password', identities: {} },
  })}.`;
};
const string = (value) => ({ stringValue: value });
const documentName = (path) =>
  `projects/${project}/databases/(default)/documents/${path}`;

async function request(path, { uid, admin = false, method = 'GET', body } = {}) {
  const response = await fetch(`${root}/${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(admin || uid
        ? { Authorization: `Bearer ${admin ? 'owner' : token(uid)}` }
        : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: response.status, body: await response.text() };
}

async function commit(uid, writes, admin = false) {
  return fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${admin ? 'owner' : token(uid)}`,
    },
    body: JSON.stringify({ writes }),
  });
}

async function expectStatus(label, expected, path, options) {
  const response = await request(path, options);
  assert.equal(
    response.status,
    expected,
    `${label}: ${response.body}`,
  );
  console.log(`PASS ${label}`);
}

const runId = Date.now().toString(36);
const coupleId = `chat-rules-test-${runId}`;
const messageId = `message-one-${runId}`;
const stamp = { timestampValue: new Date().toISOString() };
const seeded = await commit(null, [
  {
    update: {
      name: documentName(`couples/${coupleId}`),
      fields: {
        memberIds: {
          arrayValue: { values: [string('alice'), string('bob')] },
        },
        inviteCode: string('TESTCODE'),
        createdAt: stamp,
      },
    },
  },
  {
    update: {
      name: documentName(`couples/${coupleId}/messages/${messageId}`),
      fields: {
        text: string('Hello from the emulator'),
        senderId: string('alice'),
        createdAt: stamp,
      },
    },
  },
], true);
assert.equal(seeded.status, 200, `Seed chat records: ${await seeded.text()}`);

const photoMessage = (id, publicId, mediaKind) => ({
  update: {
    name: documentName(`couples/${coupleId}/messages/${id}`),
    fields: {
      text: string(''),
      senderId: string('alice'),
      type: string('image'),
      mediaUrl: string('https://res.cloudinary.com/b8nacntv/image/upload/v1/ourly/chat/chat-rules-test/alice/asset-123.jpg'),
      mediaPublicId: string(publicId),
      ...(mediaKind ? { mediaKind: string(mediaKind) } : {}),
    },
  },
  updateTransforms: [
    { fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME' },
  ],
});
let response = await commit('alice', [photoMessage('photo-message', 'ourly/chat/chat-rules-test/alice/asset-123')]);
assert.equal(response.status, 200, `Valid image message with asset metadata: ${await response.text()}`);
response = await commit('alice', [photoMessage('invalid-photo-message', 'ourly/profile/chat-rules-test/alice/asset-123')]);
assert.equal(response.status, 403, 'chat message cannot reference media from another purpose');
response = await commit('alice', [photoMessage('gif-message', 'ourly/chat/chat-rules-test/alice/gif-123', 'gif')]);
assert.equal(response.status, 200, `Valid GIF metadata: ${await response.text()}`);
response = await commit('alice', [photoMessage('sticker-message', 'ourly/chat/chat-rules-test/alice/sticker-123', 'sticker')]);
assert.equal(response.status, 200, `Valid sticker metadata: ${await response.text()}`);
response = await commit('alice', [photoMessage('invalid-media-kind', 'ourly/chat/chat-rules-test/alice/bad-123', 'video')]);
assert.equal(response.status, 403, 'image mediaKind must be gif or sticker');
console.log('PASS chat image, GIF, and sticker messages accept only scoped metadata');

const reactionsPath = `couples/${coupleId}/messages/${messageId}?updateMask.fieldPaths=reactions`;
const reactionWrite = (reactions, uid) =>
  request(reactionsPath, {
    uid,
    method: 'PATCH',
    body: {
      fields: {
        reactions: {
          mapValue: {
            fields: Object.fromEntries(
              Object.entries(reactions).map(([key, value]) => [
                key,
                string(value),
              ]),
            ),
          },
        },
      },
    },
  });

response = await reactionWrite({ alice: '❤️' }, 'alice');
assert.equal(response.status, 200, `Own reaction: ${response.body}`);
console.log('PASS member can add a reaction under their stable UID');

response = await reactionWrite({ alice: '❤️', bob: '👍' }, 'bob');
assert.equal(response.status, 200, `Partner reaction: ${response.body}`);
console.log('PASS partner can add a separate reaction');

response = await reactionWrite({ alice: '❤️', bob: '😢' }, 'alice');
assert.equal(response.status, 403, 'A member must not change the other UID reaction');
console.log('PASS member cannot change the partner reaction');

response = await reactionWrite({ alice: '❤️', bob: '👍', eve: '😂' }, 'eve');
assert.equal(response.status, 403, 'Non-member reactions must be denied');
console.log('PASS non-member cannot write a reaction');

response = await reactionWrite({ alice: '🔥', bob: '👍' }, 'alice');
assert.equal(response.status, 403, 'Unsupported emoji reactions must be denied');
console.log('PASS unsupported reaction is denied');

const pinPath = `couples/${coupleId}/pins/${messageId}`;
const makePin = (targetMessage, pinnedBy) => ({
  update: {
    name: documentName(`couples/${coupleId}/pins/${targetMessage}`),
    fields: {
      messageId: string(targetMessage),
      pinnedBy: string(pinnedBy),
    },
  },
  updateTransforms: [
    { fieldPath: 'pinnedAt', setToServerValue: 'REQUEST_TIME' },
  ],
});

response = await commit('alice', [makePin(messageId, 'alice')]);
assert.equal(response.status, 200, `Valid pin: ${await response.text()}`);
console.log('PASS member can pin an existing message');

await expectStatus('partner can read shared pins', 200, pinPath, {
  uid: 'bob',
});
await expectStatus('outsider cannot read shared pins', 403, pinPath, {
  uid: 'eve',
});
await expectStatus(
  'pin keeps the original message readable',
  200,
  `couples/${coupleId}/messages/${messageId}`,
  { uid: 'bob' },
);

response = await commit('bob', [makePin(messageId, 'bob')]);
assert.equal(response.status, 403, 'Duplicate pin updates must be denied');
console.log('PASS duplicate pin cannot overwrite the existing record');

response = await commit('alice', [makePin('missing-message', 'alice')]);
assert.equal(response.status, 403, 'Missing messages cannot be pinned');
console.log('PASS nonexistent message cannot be pinned');

response = await commit('eve', [makePin(messageId, 'eve')]);
assert.equal(response.status, 403, 'Non-members cannot pin messages');
console.log('PASS non-member cannot create a pin');

await expectStatus('partner can unpin a shared message', 200, pinPath, {
  uid: 'bob',
  method: 'DELETE',
});

const typingPath = `couples/${coupleId}/typing/alice`;
const makeTyping = (uid, isTyping, extra = {}) => ({
  update: {
    name: documentName(`couples/${coupleId}/typing/${uid}`),
    fields: {
      uid: string(uid),
      isTyping: { booleanValue: isTyping },
      ...extra,
    },
  },
  updateTransforms: [
    { fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME' },
  ],
});

response = await commit('alice', [makeTyping('alice', true)]);
assert.equal(response.status, 200, `Valid typing start: ${await response.text()}`);
console.log('PASS authenticated member can publish typing state');
await expectStatus('partner can read typing state', 200, typingPath, {uid: 'bob'});
await expectStatus('outsider cannot read typing state', 403, typingPath, {uid: 'eve'});
response = await commit('bob', [makeTyping('alice', false)]);
assert.equal(response.status, 403, 'Partner cannot overwrite the sender typing state');
console.log('PASS partner cannot overwrite another user typing state');
response = await commit('eve', [makeTyping('eve', true)]);
assert.equal(response.status, 403, 'Outsider cannot write typing state in the couple');
console.log('PASS outsider cannot write typing state');
response = await commit('alice', [makeTyping('alice', false)]);
assert.equal(response.status, 200, `Valid typing stop: ${await response.text()}`);
console.log('PASS authenticated member can clear typing state');
response = await commit('alice', [makeTyping('alice', true, {draft: string('secret draft')})]);
assert.equal(response.status, 403, 'Typing documents must not contain draft text');
console.log('PASS typing state rejects draft text');

const textDeleteId = `delete-text-${runId}`;
const receiverDeleteId = `receiver-delete-${runId}`;
const deletionSeed = await commit(null, [
  {
    update: {
      name: documentName(`couples/${coupleId}/messages/${textDeleteId}`),
      fields: {
        text: string('Text to retract'),
        senderId: string('alice'),
        createdAt: stamp,
        reactions: {
          mapValue: { fields: { alice: string('❤️') } },
        },
      },
    },
  },
  {
    update: {
      name: documentName(`couples/${coupleId}/messages/${receiverDeleteId}`),
      fields: {
        text: string('Alice message'),
        senderId: string('alice'),
        createdAt: stamp,
      },
    },
  },
  {
    update: {
      name: documentName(`couples/${coupleId}/pins/${textDeleteId}`),
      fields: {
        messageId: string(textDeleteId),
        pinnedBy: string('alice'),
        pinnedAt: stamp,
      },
    },
  },
  {
    update: {
      name: documentName(
        `couples/${coupleId}/savedMessages/alice/messages/${textDeleteId}`,
      ),
      fields: { messageId: string(textDeleteId), savedAt: stamp },
    },
  },
  {
    update: {
      name: documentName(
        `couples/${coupleId}/savedMessages/bob/messages/${textDeleteId}`,
      ),
      fields: { messageId: string(textDeleteId), savedAt: stamp },
    },
  },
  {
    update: {
      name: documentName(`couples/${coupleId}/reads/alice`),
      fields: {
        messageId: string(textDeleteId),
        readAt: stamp,
        updatedAt: stamp,
      },
    },
  },
], true);
assert.equal(deletionSeed.status, 200, `Seed deletion records: ${await deletionSeed.text()}`);

const makeDeleteMessage = (id) => ({
  update: {
    name: documentName(`couples/${coupleId}/messages/${id}`),
    fields: {
      text: string(''),
      deletedForEveryone: { booleanValue: true },
    },
  },
  updateMask: {
    fieldPaths: [
      'text',
      'mediaUrl',
      'mediaPublicId',
      'deletedForEveryone',
      'deletedAt',
    ],
  },
  updateTransforms: [
    { fieldPath: 'deletedAt', setToServerValue: 'REQUEST_TIME' },
  ],
});

const textPin = `couples/${coupleId}/pins/${textDeleteId}`;
const textSaved = `couples/${coupleId}/savedMessages/alice/messages/${textDeleteId}`;
await expectStatus('sender can read deletion transaction inputs', 200, textPin, {
  uid: 'alice',
});
await expectStatus('sender can read own saved message', 200, textSaved, {
  uid: 'alice',
});
response = await commit('alice', [
  makeDeleteMessage(textDeleteId),
  { delete: documentName(textPin) },
  { delete: documentName(textSaved) },
]);
assert.equal(response.status, 200, `Sender deletion for everyone: ${await response.text()}`);
console.log('PASS original sender retracts text and removes only related pin/save');

const getFields = async (label, path, uid) => {
  const result = await request(path, { uid });
  assert.equal(result.status, 200, `${label}: ${result.body}`);
  return JSON.parse(result.body).fields;
};
const deletedText = await getFields(
  'partner can read the retracted message',
  `couples/${coupleId}/messages/${textDeleteId}`,
  'bob',
);
assert.equal(deletedText.text.stringValue, '');
assert.equal(deletedText.deletedForEveryone.booleanValue, true);
assert.equal(deletedText.createdAt.timestampValue, stamp.timestampValue);
assert.ok(deletedText.deletedAt.timestampValue);
assert.equal(deletedText.reactions.mapValue.fields.alice.stringValue, '❤️');
assert.equal(
  (await getFields(
    'read receipt remains intact',
    `couples/${coupleId}/reads/alice`,
    'bob',
  )).messageId.stringValue,
  textDeleteId,
);
console.log('PASS retraction preserves the message timestamp and read receipt');
await expectStatus('retracted pin is gone', 404, textPin, { uid: 'alice' });
await expectStatus('sender saved reference is gone', 404, textSaved, {
  uid: 'alice',
});
await expectStatus(
  'partner saved reference is preserved',
  200,
  `couples/${coupleId}/savedMessages/bob/messages/${textDeleteId}`,
  { uid: 'bob' },
);
await expectStatus(
  'clients cannot hard-delete chat history',
  403,
  `couples/${coupleId}/messages/${textDeleteId}`,
  { uid: 'alice', method: 'DELETE' },
);

response = await commit('bob', [makeDeleteMessage(receiverDeleteId)]);
assert.equal(response.status, 403, 'A receiver cannot retract the sender message');
console.log('PASS receiver is denied Delete for Everyone');
for (const uid of ['alice', 'bob']) {
  const fields = await getFields(
    'receiver-denied message remains readable',
    `couples/${coupleId}/messages/${receiverDeleteId}`,
    uid,
  );
  assert.equal(fields.text.stringValue, 'Alice message');
  assert.equal(fields.deletedForEveryone, undefined);
}

for (const id of ['photo-message', 'gif-message', 'sticker-message']) {
  response = await commit('alice', [makeDeleteMessage(id)]);
  assert.equal(response.status, 200, `Sender deletion of ${id}: ${await response.text()}`);
  const fields = await getFields(
    `partner can read retracted ${id}`,
    `couples/${coupleId}/messages/${id}`,
    'bob',
  );
  assert.equal(fields.text.stringValue, '');
  assert.equal(fields.deletedForEveryone.booleanValue, true);
  assert.equal(fields.mediaUrl, undefined);
  assert.equal(fields.mediaPublicId, undefined);
  assert.equal(fields.mediaKind?.stringValue, id === 'gif-message' ? 'gif' : id === 'sticker-message' ? 'sticker' : undefined);
}
console.log('PASS sender retraction scrubs photo, GIF, and sticker media references');

response = await commit('alice', [makeDeleteMessage(textDeleteId)]);
assert.equal(response.status, 403, 'A retracted message cannot be retracted again');

const hiddenPath = (uid, id) =>
  `couples/${coupleId}/hiddenMessages/${uid}/messages/${id}`;
const hiddenCollectionPath = (uid) =>
  `couples/${coupleId}/hiddenMessages/${uid}/messages`;
const makeHideForMe = (uid, id) => ({
  update: {
    name: documentName(hiddenPath(uid, id)),
    fields: { messageId: string(id) },
  },
  updateTransforms: [
    { fieldPath: 'hiddenAt', setToServerValue: 'REQUEST_TIME' },
  ],
});

response = await commit('alice', [makeHideForMe('alice', messageId)]);
assert.equal(response.status, 200, `Alice hides for herself: ${await response.text()}`);
response = await commit('bob', [makeHideForMe('bob', messageId)]);
assert.equal(response.status, 200, `Bob hides for himself: ${await response.text()}`);
console.log('PASS each account independently hides the same message for itself');

await expectStatus('Alice can read her hidden marker after reopening', 200, hiddenPath('alice', messageId), {
  uid: 'alice',
});
await expectStatus('Bob can read his hidden marker after reopening', 200, hiddenPath('bob', messageId), {
  uid: 'bob',
});
await expectStatus('Alice can list her hidden markers', 200, hiddenCollectionPath('alice'), {
  uid: 'alice',
});
await expectStatus('Bob can list his hidden markers', 200, hiddenCollectionPath('bob'), {
  uid: 'bob',
});
await expectStatus('Alice cannot read Bob hidden markers', 403, hiddenPath('bob', messageId), {
  uid: 'alice',
});
await expectStatus('Bob cannot read Alice hidden markers', 403, hiddenPath('alice', messageId), {
  uid: 'bob',
});
await expectStatus('Alice cannot list Bob hidden markers', 403, hiddenCollectionPath('bob'), {
  uid: 'alice',
});
await expectStatus('outsider cannot list hidden markers', 403, hiddenCollectionPath('alice'), {
  uid: 'eve',
});
for (const uid of ['alice', 'bob']) {
  const fields = await getFields(
    'hidden message remains shared',
    `couples/${coupleId}/messages/${messageId}`,
    uid,
  );
  assert.equal(fields.text.stringValue, 'Hello from the emulator');
  assert.equal(fields.deletedForEveryone, undefined);
}
console.log('PASS Delete for You leaves the original message visible to both partners');

response = await commit('alice', [makeHideForMe('alice', messageId)]);
assert.equal(response.status, 200, `Repeated hide remains idempotent: ${await response.text()}`);
response = await commit('bob', [makeHideForMe('alice', messageId)]);
assert.equal(response.status, 403, 'A partner cannot write another user hidden marker');
response = await request(hiddenPath('alice', messageId), {
  uid: 'alice',
  method: 'DELETE',
});
assert.equal(response.status, 403, 'A hidden marker cannot be removed by a client');
console.log('PASS hide marker updates remain private, idempotent, and durable');
