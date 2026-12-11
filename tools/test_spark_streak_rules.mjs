import assert from 'node:assert/strict';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host));

const project = 'ourly-fefb7';
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (uid) => `${encode({alg: 'none', typ: 'JWT'})}.${encode({
  sub: uid,
  user_id: uid,
  aud: project,
  iss: `https://securetoken.google.com/${project}`,
  iat: 1,
  exp: 4102444800,
  auth_time: 1,
  firebase: {sign_in_provider: 'password', identities: {}},
})}.`;
const value = (type, data) => ({[type]: data});
const string = (data) => value('stringValue', data);
const integer = (data) => value('integerValue', String(data));
const timestamp = (data) => value('timestampValue', data);
const nullValue = value('nullValue', null);
const array = (items) => value('arrayValue', {
  values: items.map(string),
});
const map = (fields) => value('mapValue', {fields});
const doc = (path) => `projects/${project}/databases/(default)/documents/${path}`;
const authHeader = (uid, admin = false) =>
  `Bearer ${admin ? 'owner' : token(uid)}`;

async function commit(uid, writes, admin = false) {
  return fetch(`${root}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: authHeader(uid, admin),
    },
    body: JSON.stringify({writes}),
  });
}

async function assertStatus(response, expected, message) {
  assert.equal(response.status, expected, `${message}: ${await response.text()}`);
}

function manilaDate(date = new Date()) {
  return new Date(date.getTime() + 8 * 60 * 60 * 1000)
    .toISOString()
    .slice(0, 10);
}

function manilaMonth(date = new Date()) {
  return manilaDate(date).slice(0, 7);
}

const coupleId = `spark-streak-${Date.now()}`;
const messageId = 'valid-message';
const messagePath = `couples/${coupleId}/messages/${messageId}`;
const statePath = `couples/${coupleId}/streak/state`;
const interactionId = `messages_${messageId}`;
const interactionPath =
  `couples/${coupleId}/streakInteractions/${interactionId}`;
const today = manilaDate();
const month = manilaMonth();
const yesterday = new Date(Date.now() - 24 * 60 * 60 * 1000);
const missedDate = manilaDate(yesterday);
const restoredDateKeys = [];

await assertStatus(
  await commit(null, [{
    update: {
      name: doc(`couples/${coupleId}`),
      fields: {
        memberIds: array(['alice', 'bob']),
        inviteCode: string('TESTCODE'),
        createdAt: timestamp(new Date().toISOString()),
      },
    },
  }], true),
  200,
  'seed couple',
);

await assertStatus(
  await commit('alice', [{
    update: {
      name: doc(messagePath),
      fields: {
        text: string('A streak message'),
        senderId: string('alice'),
        type: string('text'),
      },
    },
    updateTransforms: [{
      fieldPath: 'createdAt',
      setToServerValue: 'REQUEST_TIME',
    }],
    currentDocument: {exists: false},
  }]),
  200,
  'create qualifying message',
);

const stateFields = {
  currentStreak: integer(1),
  longestStreak: integer(1),
  lastCompletedDate: string(today),
  activeDates: map({alice: string(today)}),
  celebratedMilestones: array([]),
  restoreUsage: map({}),
  calendarTimeZone: string('Asia/Manila'),
  partnerAActiveDate: string(today),
  partnerBActiveDate: nullValue,
  latestMilestone: integer(0),
  lastInteractionUid: string('alice'),
  lastInteractionKind: string('messages'),
  lastInteractionSourceId: string(messageId),
  lastInteractionEventId: string(interactionId),
  lastInteractionDate: string(today),
};
const activation = await commit('alice', [
  {
    update: {
      name: doc(interactionPath),
      fields: {
        uid: string('alice'),
        kind: string('messages'),
        sourceId: string(messageId),
      },
    },
    updateTransforms: [{
      fieldPath: 'createdAt',
      setToServerValue: 'REQUEST_TIME',
    }],
    currentDocument: {exists: false},
  },
  {
    update: {name: doc(statePath), fields: stateFields},
    updateTransforms: [
      {fieldPath: 'streakStartedAt', setToServerValue: 'REQUEST_TIME'},
      {fieldPath: 'lastInteractionAt', setToServerValue: 'REQUEST_TIME'},
      {fieldPath: 'streakUpdatedAt', setToServerValue: 'REQUEST_TIME'},
    ],
    currentDocument: {exists: false},
  },
]);
await assertStatus(activation, 200, 'activate streak from a valid message');

await assertStatus(
  await fetch(`${root}/couples/${coupleId}/streakInteractions/missing`, {
    headers: {Authorization: authHeader('alice')},
  }),
  404,
  'allow a member to check an absent idempotency receipt',
);
await assertStatus(
  await fetch(`${root}/${interactionPath}`, {
    headers: {Authorization: authHeader('bob')},
  }),
  403,
  'deny reading another member’s receipt',
);
const outsiderRead = await fetch(`${root}/${statePath}`, {
  headers: {Authorization: authHeader('outsider')},
});
await assertStatus(outsiderRead, 403, 'deny outsider read');
await assertStatus(
  await commit('alice', [{
    update: {name: doc(statePath), fields: {
      currentStreak: integer(999),
      longestStreak: integer(999),
    }},
  }]),
  403,
  'deny a forged streak increment',
);
await assertStatus(
  await commit('alice', [{
    update: {
      name: doc(interactionPath),
      fields: {uid: string('alice')},
    },
  }]),
  403,
  'deny duplicate interaction receipt',
);
await assertStatus(
  await commit('outsider', [{
    update: {
      name: doc(`couples/${coupleId}/streakInteractions/fake`),
      fields: {uid: string('outsider')},
    },
  }]),
  403,
  'deny outsider receipt',
);

async function createActivitySource(kind, sourceId) {
  const sourcePath = `couples/${coupleId}/${kind}/${sourceId}`;
  const fields = kind === 'messages'
    ? {
        text: string('Second message'),
        senderId: string('alice'),
        type: string('text'),
      }
    : {authorId: string('alice')};
  await assertStatus(
    await commit(kind === 'messages' ? 'alice' : null, [{
      update: {name: doc(sourcePath), fields},
      updateTransforms: [{
        fieldPath: 'createdAt',
        setToServerValue: 'REQUEST_TIME',
      }],
      currentDocument: {exists: false},
    }], kind !== 'messages'),
    200,
    `create ${kind} activity`,
  );
}

async function recordActivity(kind, sourceId, count) {
  const eventId = `${kind}_${sourceId}`;
  const activityState = {
    ...stateFields,
    currentStreak: integer(count),
    longestStreak: integer(count),
    lastInteractionKind: string(kind),
    lastInteractionSourceId: string(sourceId),
    lastInteractionEventId: string(eventId),
  };
  return commit('alice', [
    {
      update: {
        name: doc(`couples/${coupleId}/streakInteractions/${eventId}`),
        fields: {
          uid: string('alice'),
          kind: string(kind),
          sourceId: string(sourceId),
        },
      },
      updateTransforms: [{
        fieldPath: 'createdAt',
        setToServerValue: 'REQUEST_TIME',
      }],
      currentDocument: {exists: false},
    },
    {
      update: {name: doc(statePath), fields: activityState},
      updateMask: {
        fieldPaths: [
          'currentStreak',
          'longestStreak',
          'lastCompletedDate',
          'activeDates',
          'celebratedMilestones',
          'restoreUsage',
          'calendarTimeZone',
          'partnerAActiveDate',
          'partnerBActiveDate',
          'lastInteractionUid',
          'lastInteractionKind',
          'lastInteractionSourceId',
          'lastInteractionEventId',
          'lastInteractionDate',
          'lastInteractionAt',
          'streakUpdatedAt',
        ],
      },
      updateTransforms: [
        {fieldPath: 'lastInteractionAt', setToServerValue: 'REQUEST_TIME'},
        {fieldPath: 'streakUpdatedAt', setToServerValue: 'REQUEST_TIME'},
      ],
    },
  ]);
}

await createActivitySource('messages', 'same-day-message');
await assertStatus(
  await recordActivity('messages', 'same-day-message', 2),
  403,
  'deny a second increment on the same Manila day',
);
await assertStatus(
  await recordActivity('messages', 'same-day-message', 1),
  200,
  'allow additional daily activity without incrementing twice',
);
for (const kind of ['notes', 'plans', 'memories']) {
  const sourceId = `activity-${kind}`;
  await createActivitySource(kind, sourceId);
  await assertStatus(
    await recordActivity(kind, sourceId, 1),
    200,
    `allow ${kind} to activate the shared streak`,
  );
}

const hiddenPath =
  `couples/${coupleId}/hiddenMessages/alice/messages/${messageId}`;
await assertStatus(
  await commit('bob', [{
    update: {
      name: doc(hiddenPath),
      fields: {messageId: string(messageId)},
    },
    updateTransforms: [{
      fieldPath: 'hiddenAt',
      setToServerValue: 'REQUEST_TIME',
    }],
    currentDocument: {exists: false},
  }]),
  403,
  'deny another member hiding a message for Alice',
);
await assertStatus(
  await commit('alice', [{
    update: {
      name: doc(hiddenPath),
      fields: {messageId: string(messageId)},
    },
    updateTransforms: [{
      fieldPath: 'hiddenAt',
      setToServerValue: 'REQUEST_TIME',
    }],
    currentDocument: {exists: false},
  }]),
  200,
  'allow a member to hide a message for herself',
);
await assertStatus(
  await commit('bob', [{
    update: {
      name: doc(messagePath),
      fields: {
        text: string(''),
        deletedForEveryone: value('booleanValue', true),
      },
    },
    updateMask: {fieldPaths: ['text', 'deletedForEveryone', 'deletedAt']},
    updateTransforms: [{
      fieldPath: 'deletedAt',
      setToServerValue: 'REQUEST_TIME',
    }],
  }]),
  403,
  'deny deleting someone else’s message for everyone',
);
await assertStatus(
  await commit('alice', [{
    update: {
      name: doc(messagePath),
      fields: {
        text: string(''),
        deletedForEveryone: value('booleanValue', true),
      },
    },
    updateMask: {fieldPaths: ['text', 'deletedForEveryone', 'deletedAt']},
    updateTransforms: [{
      fieldPath: 'deletedAt',
      setToServerValue: 'REQUEST_TIME',
    }],
  }]),
  200,
  'allow the sender to tombstone a message',
);

async function seedRestoreWindow(date) {
  return commit(null, [{
    update: {
      name: doc(statePath),
      fields: {
        currentStreak: integer(7),
        longestStreak: integer(7),
        lastCompletedDate: string(missedDate),
        pendingMissedDate: string(date),
        pendingRestoreExpiresAt: timestamp(
          new Date(Date.now() + 60 * 60 * 1000).toISOString(),
        ),
      },
    },
    updateMask: {
      fieldPaths: [
        'currentStreak',
        'longestStreak',
        'lastCompletedDate',
        'pendingMissedDate',
        'pendingRestoreExpiresAt',
      ],
    },
  }], true);
}

async function restore(uid, date, used, expectedStatus) {
  await assertStatus(await seedRestoreWindow(date), 200, 'seed restore window');
  const restoredDates = [...restoredDateKeys, date].map(string);
  const usageFields = {
    ...(uid === 'bob'
      ? {alice: map({month: string(month), used: integer(5)})}
      : {}),
    [uid]: map({month: string(month), used: integer(used)}),
  };
  const response = await commit(uid, [{
    update: {
      name: doc(statePath),
      fields: {
        currentStreak: integer(7),
        longestStreak: integer(7),
        lastCompletedDate: string(date),
        restoredDates: value('arrayValue', {values: restoredDates}),
        restoreUsage: map(usageFields),
        lastRestoreUid: string(uid),
        lastRestoreMonth: string(month),
      },
    },
    updateMask: {
      fieldPaths: [
        'currentStreak',
        'longestStreak',
        'lastCompletedDate',
        'restoredDates',
        'restoreUsage',
        'lastRestoreUid',
        'lastRestoreMonth',
        'lastRestoreAt',
        'streakUpdatedAt',
        'pendingMissedDate',
        'pendingRestoreExpiresAt',
      ],
    },
    updateTransforms: [
      {fieldPath: 'lastRestoreAt', setToServerValue: 'REQUEST_TIME'},
      {fieldPath: 'streakUpdatedAt', setToServerValue: 'REQUEST_TIME'},
    ],
  }]);
  await assertStatus(response, expectedStatus, `${uid} restore #${used}`);
  if (response.status === 200) restoredDateKeys.push(date);
}

for (let used = 1; used <= 5; used++) {
  await restore('alice', `2025-02-${String(used).padStart(2, '0')}`, used, 200);
}
await restore('alice', '2025-03-01', 6, 403);
await restore('bob', '2025-03-02', 1, 200);
await restore('bob', '2025-03-02', 2, 403);

console.log(
  'Spark streak/chat rules: valid interaction activation, idempotency, paired access, sender-only deletion, private hide, and five restores per member/month verified.',
);
