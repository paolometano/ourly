import assert from 'node:assert/strict';
import {createHash, generateKeyPairSync, randomBytes, sign} from 'node:crypto';
import {test} from 'node:test';
import worker, {verifyFirebaseIdToken} from './worker.mjs';

const projectId = 'ourly-fefb7';
const cloudinaryTestSecret = randomBytes(32).toString('hex');
const {privateKey: firebasePrivateKey, publicKey: firebasePublicKey} =
  generateKeyPairSync('rsa', {modulusLength: 2048});
const {privateKey: servicePrivateKey} = generateKeyPairSync('rsa', {
  modulusLength: 2048,
});
const firebaseJwk = {
  ...firebasePublicKey.export({format: 'jwk'}),
  kid: 'test-key-1',
  use: 'sig',
  alg: 'RS256',
};
const servicePrivatePem = servicePrivateKey.export({
  type: 'pkcs8',
  format: 'pem',
});
const b64url = (value) => Buffer.from(value).toString('base64url');

function firebaseToken(uid, overrides = {}) {
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({alg: 'RS256', kid: 'test-key-1'}));
  const claims = b64url(JSON.stringify({
    aud: projectId,
    iss: `https://securetoken.google.com/${projectId}`,
    sub: uid,
    iat: now,
    exp: now + 3600,
    auth_time: now,
    ...overrides,
  }));
  const input = `${header}.${claims}`;
  return `${input}.${sign('RSA-SHA256', Buffer.from(input), firebasePrivateKey).toString('base64url')}`;
}

function encodeValue(value) {
  if (value === null) return {nullValue: null};
  if (typeof value === 'string') return {stringValue: value};
  if (typeof value === 'boolean') return {booleanValue: value};
  if (typeof value === 'number' && Number.isInteger(value)) {
    return {integerValue: String(value)};
  }
  if (Array.isArray(value)) return {arrayValue: {values: value.map(encodeValue)}};
  if (typeof value === 'object') {
    return {
      mapValue: {
        fields: Object.fromEntries(
          Object.entries(value).map(([key, item]) => [key, encodeValue(item)]),
        ),
      },
    };
  }
  throw new Error(`Unsupported test value: ${value}`);
}

const fields = (value) =>
  Object.fromEntries(
    Object.entries(value).map(([key, item]) => [key, encodeValue(item)]),
  );

const json = (value, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: {'content-type': 'application/json'},
  });

function setupFetch({
  kind = 'messages',
  senderId = 'alice',
  preferences = {},
  tokens = ['device-token'],
  eventData = {},
  account = {disabled: false, validSince: '0'},
} = {}) {
  const eventTime = new Date().toISOString();
  const eventPath = `couples/c1/${kind}/m1`;
  const notificationId = createHash('sha256')
    .update(eventPath)
    .digest('hex');
  const event = {
    ...(kind === 'messages' ? {senderId} : {authorId: senderId}),
    text: 'Hello partner',
    type: 'text',
    createdAt: eventTime,
    ...eventData,
  };
  const docs = new Map([
    ['couples/c1', {
      memberIds: ['alice', 'bob'],
    }],
    [eventPath, event],
    ['users/alice', {coupleId: 'c1'}],
    ['users/bob', {
      coupleId: 'c1',
      fcmTokens: tokens,
      notificationPreferences: preferences,
    }],
    ['couples/c1/profiles/alice', {name: 'Alice'}],
  ]);
  let updateTime = 1;
  const documentUpdateTimes = new Map();
  const calls = [];
  const mockFetch = async (input, options = {}) => {
    const url = new URL(input);
    calls.push({url: url.toString(), options});
    if (url.hostname === 'identitytoolkit.googleapis.com') {
      const requestBody = JSON.parse(options.body);
      const claims = JSON.parse(
        Buffer.from(requestBody.idToken.split('.')[1], 'base64url').toString(),
      );
      return json({
        users: [{localId: claims.sub, ...account}],
      });
    }
    if (url.toString().startsWith(
      'https://www.googleapis.com/service_accounts/v1/jwk/',
    )) {
      return json({keys: [firebaseJwk]});
    }
    if (url.toString() === 'https://oauth2.googleapis.com/token') {
      return json({access_token: 'google-access-token', expires_in: 3600});
    }
    if (url.hostname === 'firestore.googleapis.com' && options.method !== 'POST') {
      const path = decodeURIComponent(
        url.pathname.split('/documents/')[1] || '',
      );
      const record = docs.get(path);
      if (!record) return json({error: {status: 'NOT_FOUND'}}, 404);
      let currentUpdateTime = documentUpdateTimes.get(path);
      if (!currentUpdateTime) {
        currentUpdateTime = new Date(updateTime++).toISOString();
        documentUpdateTimes.set(path, currentUpdateTime);
      }
      return json({
        name: `projects/${projectId}/databases/(default)/documents/${path}`,
        updateTime: currentUpdateTime,
        fields: fields(record),
      });
    }
    if (
      url.hostname === 'firestore.googleapis.com' &&
      url.pathname.endsWith('/documents:commit')
    ) {
      const requestBody = JSON.parse(options.body);
      const write = requestBody.writes[0];
      const path = decodeURIComponent(
        write.update.name.split('/documents/')[1],
      );
      const precondition = write.currentDocument;
      if (
        (precondition?.exists === false && docs.has(path)) ||
        (precondition?.updateTime &&
          precondition.updateTime !== documentUpdateTimes.get(path))
      ) {
        return json({error: {status: 'FAILED_PRECONDITION'}}, 409);
      }
      const previous = docs.get(path) || {};
      const encodedFields = write.update.fields;
      const next = Object.fromEntries(
        Object.entries(encodedFields).map(([key, value]) => {
          if ('stringValue' in value || 'timestampValue' in value) {
            return [key, value.stringValue ?? value.timestampValue];
          }
          if ('integerValue' in value) return [key, Number(value.integerValue)];
          if ('doubleValue' in value) return [key, value.doubleValue];
          if ('nullValue' in value) return [key, null];
          if ('booleanValue' in value) return [key, value.booleanValue];
          return [key, value];
        }),
      );
      const mask = write.updateMask?.fieldPaths || Object.keys(next);
      docs.set(path, {
        ...previous,
        ...Object.fromEntries(mask.map((key) => [key, next[key]])),
      });
      documentUpdateTimes.set(path, new Date(updateTime++).toISOString());
      return json({writeResults: [{}]});
    }
    if (
      url.hostname === 'fcm.googleapis.com' &&
      url.pathname.endsWith('/messages:send')
    ) {
      return json({name: 'projects/ourly-fefb7/messages/1'});
    }
    throw new Error(`Unexpected mocked request: ${url}`);
  };
  return {mockFetch, docs, calls, notificationId};
}

function makeRequest(uid = 'alice', body = {
  coupleId: 'c1',
  kind: 'messages',
  documentId: 'm1',
}, {origin, headers = {}} = {}) {
  return new Request('https://worker.test/deliver', {
    method: 'POST',
    headers: {
      authorization: `Bearer ${firebaseToken(uid)}`,
      'content-type': 'application/json',
      ...(origin ? {origin} : {}),
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

function workerEnv(mockFetch, {rateLimitSuccess = true} = {}) {
  return {
    FIREBASE_PROJECT_ID: projectId,
    PRIVATE_MEDIA_ENABLED: 'true',
    PRIVATE_FIRESTORE_MEDIA_ENABLED: 'true',
    FIREBASE_WEB_API_KEY: 'public-test-api-key',
    GOOGLE_SERVICE_ACCOUNT_EMAIL: 'ourly-worker@ourly-fefb7.iam.gserviceaccount.com',
    GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY: servicePrivatePem,
    CLOUDINARY_CLOUD_NAME: 'test-cloud',
    CLOUDINARY_API_KEY: 'test-cloudinary-key',
    CLOUDINARY_API_SECRET: cloudinaryTestSecret,
    CORS_ALLOWED_ORIGINS: 'https://ourly.example.com',
    MEDIA_UPLOAD_LIMITER: {
      async limit() { return {success: rateLimitSuccess}; },
    },
    MEDIA_DOWNLOAD_LIMITER: {
      async limit() { return {success: rateLimitSuccess}; },
    },
    FETCH: mockFetch,
  };
}

function makeUploadRequest({
  uid = 'alice',
  token = firebaseToken(uid),
  purpose = 'chat',
  coupleId = 'c1',
  mediaType = 'image',
  uploadId = '12345678-1234-4234-8234-123456789abc',
  extraField,
} = {}) {
  const body = {
    purpose,
    coupleId,
    mediaType,
    uploadId,
    ...(extraField ? {[extraField]: 'attacker-value'} : {}),
  };
  return new Request('https://worker.test/media/sign', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      authorization: 'Bearer ' + token,
    },
    body: JSON.stringify(body),
  });
}

function makePrivateUploadRequest({
  uid = 'alice',
  token = firebaseToken(uid),
  purpose = 'memory',
  coupleId = 'c1',
  mediaType = 'image',
  contentType = 'image/png',
  uploadId = '12345678-1234-4234-8234-123456789abc',
  bytes = Uint8Array.from([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
    0, 0, 0, 0, 0, 0, 0, 0,
  ]),
  extraHeaders = {},
} = {}) {
  return new Request('https://worker.test/media/upload', {
    method: 'POST',
    headers: {
      authorization: 'Bearer ' + token,
      'content-type': contentType,
      'content-length': String(bytes.byteLength),
      'x-media-purpose': purpose,
      'x-media-couple-id': purpose === 'profile' ? '' : coupleId,
      'x-media-type': mediaType,
      'x-media-upload-id': uploadId,
      ...extraHeaders,
    },
    body: bytes,
  });
}

const validPngFixture = Uint8Array.from(Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/xR8AAAAASUVORK5CYII=',
  'base64',
));

function makePaddedPng(byteCount) {
  const prefix = validPngFixture.subarray(0, validPngFixture.length - 12);
  const end = validPngFixture.subarray(validPngFixture.length - 12);
  const payload = new Uint8Array(byteCount - validPngFixture.length - 12);
  payload.set(new TextEncoder().encode('Comment\0'));
  payload.fill(0x78, 8);
  const chunk = new Uint8Array(payload.length + 12);
  const view = new DataView(chunk.buffer);
  view.setUint32(0, payload.length);
  chunk.set(new TextEncoder().encode('tEXt'), 4);
  chunk.set(payload, 8);

  let crc = 0xffffffff;
  for (const byte of chunk.subarray(4, chunk.length - 4)) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
    }
  }
  view.setUint32(chunk.length - 4, (crc ^ 0xffffffff) >>> 0);

  const png = new Uint8Array(prefix.length + chunk.length + end.length);
  png.set(prefix);
  png.set(chunk, prefix.length);
  png.set(end, prefix.length + chunk.length);
  return png;
}

function makeFirestoreMediaUploadRequest({
  uid = 'alice',
  token = firebaseToken(uid),
  purpose = 'memory',
  coupleId = 'c1',
  contentType = 'image/png',
  uploadId = '12345678-1234-4234-8234-123456789abc',
  bytes = validPngFixture,
  checksum,
  extraHeaders = {},
} = {}) {
  const digest = checksum || createHash('sha256').update(bytes).digest('hex');
  return new Request('https://worker.test/media/firestore/upload', {
    method: 'POST',
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': contentType,
      'content-length': String(bytes.byteLength),
      'x-media-purpose': purpose,
      'x-media-couple-id': coupleId,
      'x-media-upload-id': uploadId,
      'x-media-sha256': digest,
      ...extraHeaders,
    },
    body: bytes,
  });
}

function makeFirestoreMediaDeleteRequest({
  uid = 'alice',
  token = firebaseToken(uid),
  coupleId = 'c1',
  assetId = '0123456789abcdef0123456789abcdef',
  extra = {},
} = {}) {
  const body = JSON.stringify({coupleId, assetId, ...extra});
  return new Request('https://worker.test/media/firestore/delete', {
    method: 'POST',
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': 'application/json',
      'content-length': String(Buffer.byteLength(body)),
    },
    body,
  });
}

function setupFirestoreMediaFetch(options = {}) {
  const setup = setupFetch(options);
  const documentVersions = new Map();
  let version = 1;
  const mockFetch = async (input, requestOptions = {}) => {
    const url = new URL(input);
    if (url.hostname !== 'firestore.googleapis.com') {
      return setup.mockFetch(input, requestOptions);
    }
    setup.calls.push({url: url.toString(), options: requestOptions});
    if (!url.pathname.endsWith('/documents:commit') && requestOptions.method !== 'POST') {
      const path = decodeURIComponent(url.pathname.split('/documents/')[1] || '');
      const record = setup.docs.get(path);
      if (!record) return json({error: {status: 'NOT_FOUND'}}, 404);
      let updateTime = documentVersions.get(path);
      if (!updateTime) {
        updateTime = new Date(version++).toISOString();
        documentVersions.set(path, updateTime);
      }
      return json({
        name: `projects/${projectId}/databases/(default)/documents/${path}`,
        updateTime,
        fields: fields(record),
      });
    }
    const body = JSON.parse(requestOptions.body);
    const pending = [];
    for (const write of body.writes) {
      const encodedName = write.update?.name || write.delete;
      const path = decodeURIComponent(encodedName.split('/documents/')[1]);
      const currentVersion = documentVersions.get(path);
      if (
        (write.currentDocument?.exists === false && setup.docs.has(path)) ||
        (write.currentDocument?.exists === true && !setup.docs.has(path)) ||
        (write.currentDocument?.updateTime &&
          write.currentDocument.updateTime !== currentVersion)
      ) {
        return json({error: {status: 'FAILED_PRECONDITION'}}, 409);
      }
      pending.push(write.delete
        ? {path, delete: true}
        : {path, fields: decodeFirestoreFields(write.update.fields)});
    }
    for (const write of pending) {
      if (write.delete) {
        setup.docs.delete(write.path);
        documentVersions.delete(write.path);
      } else {
        setup.docs.set(write.path, write.fields);
        documentVersions.set(write.path, new Date(version++).toISOString());
      }
    }
    return json({writeResults: pending.map(() => ({}))});
  };
  return {...setup, mockFetch};
}

function decodeFirestoreValue(value) {
  if ('stringValue' in value) return value.stringValue;
  if ('integerValue' in value) return Number(value.integerValue);
  if ('booleanValue' in value) return value.booleanValue;
  if ('timestampValue' in value) return value.timestampValue;
  if ('bytesValue' in value) {
    return Uint8Array.from(Buffer.from(value.bytesValue, 'base64'));
  }
  if ('arrayValue' in value) {
    return (value.arrayValue.values || []).map(decodeFirestoreValue);
  }
  if ('mapValue' in value) return decodeFirestoreFields(value.mapValue.fields);
  return undefined;
}

function decodeFirestoreFields(value) {
  return Object.fromEntries(
    Object.entries(value).map(([key, item]) => [
      key,
      decodeFirestoreValue(item),
    ]),
  );
}

function makeMediaBucket() {
  const objects = new Map();
  return {
    objects,
    async head(key) {
      const object = objects.get(key);
      if (!object) return null;
      return {
        customMetadata: object.customMetadata,
        httpMetadata: object.httpMetadata,
        size: object.size,
      };
    },
    async put(key, value, options) {
      if (options.onlyIf?.etagDoesNotMatch === '*' && objects.has(key)) return null;
      const bytes = new Uint8Array(await new Response(value).arrayBuffer());
      const object = {
        bytes,
        size: bytes.byteLength,
        customMetadata: options.customMetadata,
        httpMetadata: options.httpMetadata,
      };
      objects.set(key, object);
      return object;
    },
    async get(key, options) {
      const object = objects.get(key);
      if (!object) return null;
      const rangeHeader = options?.range?.get?.('range');
      let bytes = object.bytes;
      let range;
      if (rangeHeader) {
        const match = /^bytes=(\d+)-(\d*)$/.exec(rangeHeader);
        if (!match) throw new Error('invalid_range');
        const offset = Number(match[1]);
        const end = match[2] ? Number(match[2]) : bytes.byteLength - 1;
        bytes = bytes.slice(offset, end + 1);
        range = {offset, length: bytes.byteLength};
      }
      return {
        body: new Response(bytes).body,
        size: object.size,
        range,
        customMetadata: object.customMetadata,
        httpMetadata: object.httpMetadata,
      };
    },
    async delete(key) {
      objects.delete(key);
    },
  };
}

test('CORS allows localhost, default Firebase Hosting, and configured origins', async () => {
  for (const origin of [
    'http://localhost',
    'http://localhost:49231',
    'https://ourly-fefb7.web.app',
    'https://ourly-fefb7.firebaseapp.com',
    'https://ourly.example.com',
  ]) {
    const response = await worker.fetch(
      new Request('https://worker.test/deliver', {
        method: 'OPTIONS',
        headers: {
          origin,
          'access-control-request-method': 'POST',
          'access-control-request-headers': 'authorization,content-type',
        },
      }),
      workerEnv(async () => {
        throw new Error('Preflight must not access Firebase services');
      }),
    );
    assert.equal(response.status, 204);
    assert.equal(response.headers.get('access-control-allow-origin'), origin);
    assert.equal(
      response.headers.get('access-control-allow-methods'),
      'GET, POST, OPTIONS',
    );
    assert.equal(
      response.headers.get('access-control-allow-headers'),
      'Authorization, Content-Type, X-Media-Purpose, X-Media-Couple-Id, X-Media-Type, X-Media-Upload-Id',
    );
    assert.match(response.headers.get('vary') || '', /Origin/i);
  }
  const mediaOptions = await worker.fetch(
    new Request('https://worker.test/media/sign', {
      method: 'OPTIONS',
      headers: {
        origin: 'https://ourly.example.com',
        'access-control-request-method': 'POST',
        'access-control-request-headers': 'authorization,content-type',
      },
    }),
    workerEnv(async () => {
      throw new Error('Preflight must not access Firebase services');
    }),
  );
  assert.equal(mediaOptions.status, 204);
});

test('CORS rejects unconfigured origins, methods, and request headers', async () => {
  const deniedOrigin = await worker.fetch(
    new Request('https://worker.test/deliver', {
      method: 'OPTIONS',
      headers: {
        origin: 'https://attacker.example',
        'access-control-request-method': 'POST',
        'access-control-request-headers': 'authorization,content-type',
      },
    }),
    workerEnv(fetch),
  );
  assert.equal(deniedOrigin.status, 403);
  assert.equal(deniedOrigin.headers.get('access-control-allow-origin'), null);
  assert.match(deniedOrigin.headers.get('vary') || '', /Origin/i);

  for (const headers of [
    {'access-control-request-method': 'DELETE'},
    {
      'access-control-request-method': 'POST',
      'access-control-request-headers': 'authorization,x-custom-header',
    },
  ]) {
    const response = await worker.fetch(
      new Request('https://worker.test/deliver', {
        method: 'OPTIONS',
        headers: {origin: 'http://localhost:5173', ...headers},
      }),
      workerEnv(fetch),
    );
    assert.equal(response.status, 403);
    assert.equal(response.headers.get('access-control-allow-origin'), 'http://localhost:5173');
    assert.match(response.headers.get('vary') || '', /Origin/i);
  }
});

test('successful and failed POST responses include CORS without bypassing authentication', async () => {
  const success = setupFetch();
  const delivered = await worker.fetch(
    makeRequest('alice', undefined, {origin: 'http://localhost:54321'}),
    workerEnv(success.mockFetch),
  );
  assert.equal(delivered.status, 200);
  assert.equal(delivered.headers.get('access-control-allow-origin'), 'http://localhost:54321');
  assert.equal(
    delivered.headers.get('access-control-allow-methods'),
    'GET, POST, OPTIONS',
  );
  assert.equal(
    delivered.headers.get('access-control-allow-headers'),
    'Authorization, Content-Type, X-Media-Purpose, X-Media-Couple-Id, X-Media-Type, X-Media-Upload-Id',
  );
  assert.match(delivered.headers.get('vary') || '', /Origin/i);

  const failure = await worker.fetch(
    new Request('https://worker.test/deliver', {
      method: 'POST',
      headers: {
        origin: 'https://ourly.example.com',
        'content-type': 'application/json',
      },
      body: '{}',
    }),
    workerEnv(success.mockFetch),
  );
  assert.equal(failure.status, 401);
  assert.equal(failure.headers.get('access-control-allow-origin'), 'https://ourly.example.com');
  assert.match(failure.headers.get('vary') || '', /Origin/i);

  const rejectedOrigin = await worker.fetch(
    makeRequest('alice', undefined, {origin: 'https://attacker.example'}),
    workerEnv(success.mockFetch),
  );
  assert.equal(rejectedOrigin.status, 403);
  assert.equal(rejectedOrigin.headers.get('access-control-allow-origin'), null);
});

test('Firebase ID token verifies signature, issuer, audience, and expiry', async () => {
  const fetcher = async () => json({keys: [firebaseJwk]});
  const valid = await verifyFirebaseIdToken(
    firebaseToken('alice'),
    projectId,
    fetcher,
  );
  assert.equal(valid.uid, 'alice');

  await assert.rejects(
    verifyFirebaseIdToken(firebaseToken('alice', {aud: 'wrong-project'}), projectId, fetcher),
  );
  await assert.rejects(
    verifyFirebaseIdToken(firebaseToken('alice', {exp: 1}), projectId, fetcher),
  );
  const parts = firebaseToken('alice').split('.');
  parts[1] = b64url(JSON.stringify({aud: projectId, sub: 'attacker'}));
  await assert.rejects(
    verifyFirebaseIdToken(parts.join('.'), projectId, fetcher),
  );
});

test('authenticated media signing fixes Cloudinary parameters and restrictions', async () => {
  const {mockFetch, calls} = setupFetch();
  const response = await worker.fetch(
    makeUploadRequest(),
    workerEnv(mockFetch),
  );
  assert.equal(response.status, 200);
  const asset = await response.json();
  assert.equal(asset.resourceType, 'image');
  assert.equal(asset.uploadPreset, 'ourly_signed_image');
  assert.equal(asset.apiKey, 'test-cloudinary-key');
  assert.equal(asset.maxFileSize, 10 * 1024 * 1024);
  assert.deepEqual(asset.allowedFormats, ['jpg', 'jpeg', 'png', 'webp', 'gif']);
  assert.match(
    asset.publicId,
    /^ourly\/chat\/c1\/[a-f0-9]{20}\/12345678-1234-4234-8234-123456789abc$/,
  );
  const params = {
    overwrite: 'true',
    public_id: asset.publicId,
    timestamp: asset.timestamp,
    upload_preset: asset.uploadPreset,
  };
  const expectedSignature = createHash('sha1')
    .update(
      Object.keys(params)
        .sort()
        .map((key) => key + '=' + params[key])
        .join('&') + cloudinaryTestSecret,
    )
    .digest('hex');
  assert.equal(asset.signature, expectedSignature);
  assert.equal(JSON.stringify(asset).includes(cloudinaryTestSecret), false);
  assert.equal(
    calls.some((call) => call.url.startsWith('https://api.cloudinary.com/')),
    false,
  );
  for (const [mediaType, preset, maxFileSize, allowedFormats] of [
    ['video', 'ourly_signed_video', 50 * 1024 * 1024, ['mp4', 'mov', 'webm', '3gp']],
    ['audio', 'ourly_signed_audio', 50 * 1024 * 1024, ['m4a', 'mp3', 'wav', 'aac', 'mp4']],
  ]) {
    const typed = await worker.fetch(
      makeUploadRequest({mediaType}),
      workerEnv(mockFetch),
    );
    const signed = await typed.json();
    assert.equal(typed.status, 200);
    assert.equal(signed.uploadPreset, preset);
    assert.equal(signed.resourceType, 'video');
    assert.equal(signed.maxFileSize, maxFileSize);
    assert.deepEqual(signed.allowedFormats, allowedFormats);
  }
});

test('invalid, expired, former-partner, and outsider credentials cannot sign uploads', async () => {
  const {mockFetch, docs, calls} = setupFetch();
  const badToken = await worker.fetch(
    makeUploadRequest({token: 'not-a-token'}),
    workerEnv(mockFetch),
  );
  assert.equal(badToken.status, 401);
  const expiredToken = await worker.fetch(
    makeUploadRequest({token: firebaseToken('alice', {exp: 1})}),
    workerEnv(mockFetch),
  );
  assert.equal(expiredToken.status, 401);

  docs.set('couples/c1', {memberIds: ['alice', 'carol']});
  docs.set('users/carol', {coupleId: 'c1'});
  const formerPartner = await worker.fetch(
    makeUploadRequest({uid: 'bob'}),
    workerEnv(mockFetch),
  );
  assert.equal(formerPartner.status, 403);

  docs.set('users/eve', {coupleId: 'c1'});
  const outsider = await worker.fetch(
    makeUploadRequest({uid: 'eve'}),
    workerEnv(mockFetch),
  );
  assert.equal(outsider.status, 403);
  assert.equal(calls.some((call) => call.url.includes('/media/sign')), false);
});

test('signing rejects arbitrary parameters, types, and oversized requests', async () => {
  const {mockFetch, calls} = setupFetch();
  const invalidField = await worker.fetch(
    makeUploadRequest({extraField: 'public_id'}),
    workerEnv(mockFetch),
  );
  assert.equal(invalidField.status, 400);

  const invalidPurpose = await worker.fetch(
    makeUploadRequest({purpose: 'admin'}),
    workerEnv(mockFetch),
  );
  assert.equal(invalidPurpose.status, 400);

  const unsupported = await worker.fetch(
    makeUploadRequest({mediaType: 'application/executable'}),
    workerEnv(mockFetch),
  );
  assert.equal(unsupported.status, 400);

  const tooLarge = await worker.fetch(new Request(
    'https://worker.test/media/sign',
    {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        authorization: 'Bearer ' + firebaseToken('alice'),
      },
      body: JSON.stringify({padding: 'x'.repeat(5000)}),
    },
  ), workerEnv(mockFetch));
  assert.equal(tooLarge.status, 413);
  assert.equal(calls.some((call) => call.url.includes('/media/sign')), false);
});

test('private R2 uploads are opaque, idempotent, and streamed with private metadata', async () => {
  const {mockFetch, docs} = setupFetch();
  const bucket = makeMediaBucket();
  const env = {...workerEnv(mockFetch), MEDIA_BUCKET: bucket};
  const uploaded = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(uploaded.status, 201);
  assert.equal(uploaded.headers.get('cache-control'), 'private, no-store, max-age=0');
  const asset = await uploaded.json();
  assert.match(asset.assetId, /^[a-f0-9]{64}$/);
  assert.equal(asset.contentType, 'image/png');
  assert.equal(asset.size, 16);
  assert.equal('url' in asset, false);
  assert.equal(bucket.objects.size, 1);

  const stored = bucket.objects.get('private/' + asset.assetId);
  assert.equal(stored.customMetadata.ownerUid, 'alice');
  assert.equal(stored.customMetadata.purpose, 'memory');
  assert.equal(stored.customMetadata.coupleId, 'c1');
  assert.equal(stored.httpMetadata.cacheControl, 'private, no-store, max-age=0');
  assert.deepEqual(docs.get('_workerState/privateMediaUsage'), {
    storedBytes: 16,
    month: new Date().toISOString().slice(0, 7),
    classA: 1,
    classB: 1,
  });

  const retried = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(retried.status, 200);
  assert.equal((await retried.json()).assetId, asset.assetId);
  assert.equal(bucket.objects.size, 1);
  assert.equal(docs.get('_workerState/privateMediaUsage').storedBytes, 16);
  assert.equal(docs.get('_workerState/privateMediaUsage').classA, 1);
  assert.equal(docs.get('_workerState/privateMediaUsage').classB, 2);
});

test('private R2 prototype endpoints stay disabled unless explicitly enabled', async () => {
  const {mockFetch} = setupFetch();
  const bucket = makeMediaBucket();
  const env = {
    ...workerEnv(mockFetch),
    MEDIA_BUCKET: bucket,
    PRIVATE_MEDIA_ENABLED: 'false',
  };
  const response = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(response.status, 404);
  assert.equal(bucket.objects.size, 0);
  delete env.PRIVATE_MEDIA_ENABLED;
  const defaultDisabled = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(defaultDisabled.status, 404);
  assert.equal(bucket.objects.size, 0);
});

test('Firestore private-media endpoint defaults to disabled', async () => {
  const {mockFetch} = setupFirestoreMediaFetch();
  const env = workerEnv(mockFetch);
  delete env.PRIVATE_FIRESTORE_MEDIA_ENABLED;
  const response = await worker.fetch(makeFirestoreMediaUploadRequest(), env);
  assert.equal(response.status, 404);
});

test('Firestore private-media upload verifies and atomically publishes opaque chunks', async () => {
  const {mockFetch, docs, calls} = setupFirestoreMediaFetch();
  const request = makeFirestoreMediaUploadRequest();
  const body = new Uint8Array(await request.clone().arrayBuffer());
  const response = await worker.fetch(request, workerEnv(mockFetch));
  assert.equal(response.status, 201);
  assert.equal(response.headers.get('cache-control'), 'private, no-store, max-age=0');
  const result = await response.json();
  assert.match(result.assetId, /^[a-f0-9]{32}$/);
  assert.equal(result.byteCount, body.byteLength);
  assert.equal(result.chunkCount, 1);
  assert.equal(result.mimeType, 'image/png');
  assert.equal(result.sha256, createHash('sha256').update(body).digest('hex'));
  const assetPath = `couples/c1/mediaPocAssets/${result.assetId}`;
  assert.deepEqual(docs.get(assetPath), {
    ownerUid: 'alice',
    coupleId: 'c1',
    memberIds: ['alice', 'bob'],
    purpose: 'memory',
    mimeType: 'image/png',
    byteCount: body.byteLength,
    chunkCount: 1,
    chunkByteCounts: [body.byteLength],
    sha256: result.sha256,
    uploadId: '12345678-1234-4234-8234-123456789abc',
    verified: true,
    schemaVersion: 1,
    createdAt: docs.get(assetPath).createdAt,
  });
  assert.equal(
    Buffer.from(docs.get(`${assetPath}/chunks/0`).payload).compare(Buffer.from(body)),
    0,
  );
  assert.deepEqual(docs.get('_workerState/privateMediaQuota/alice'), {
    storedBytes: body.byteLength,
    day: new Date().toISOString().slice(0, 10),
    dailyBytes: body.byteLength,
    dailyUploads: 1,
  });
  const commit = calls.find((call) =>
    call.url.endsWith('/documents:commit') && call.options.method === 'POST');
  assert.equal(JSON.parse(commit.options.body).writes.length, 3);
});

test('Firestore private-media accepts a maximum-size image across four chunks', async () => {
  const setup = setupFirestoreMediaFetch();
  const bytes = makePaddedPng(1024 * 1024);
  assert.equal(bytes.byteLength, 1024 * 1024);
  const response = await worker.fetch(
    makeFirestoreMediaUploadRequest({bytes}),
    workerEnv(setup.mockFetch),
  );
  assert.equal(response.status, 201);
  const asset = await response.json();
  assert.equal(asset.byteCount, 1024 * 1024);
  assert.equal(asset.chunkCount, 4);

  const assetPath = `couples/c1/mediaPocAssets/${asset.assetId}`;
  const storedChunks = [0, 1, 2, 3].map((index) =>
    setup.docs.get(`${assetPath}/chunks/${index}`).payload);
  assert.deepEqual(
    storedChunks.map((chunk) => chunk.byteLength),
    [256 * 1024, 256 * 1024, 256 * 1024, 256 * 1024],
  );
  assert.deepEqual(
    Buffer.concat(storedChunks.map((chunk) => Buffer.from(chunk))),
    Buffer.from(bytes),
  );
  assert.equal(
    setup.docs.get(assetPath).sha256,
    createHash('sha256').update(bytes).digest('hex'),
  );
  assert.equal(
    setup.docs.get('_workerState/privateMediaQuota/alice').storedBytes,
    1024 * 1024,
  );
  const commit = setup.calls.find((call) =>
    call.url.endsWith('/documents:commit'));
  assert.equal(JSON.parse(commit.options.body).writes.length, 6);
});

test('Firestore private-media retry is idempotent and changed-content replay conflicts', async () => {
  const {mockFetch, docs, calls} = setupFirestoreMediaFetch();
  const env = workerEnv(mockFetch);
  const first = await worker.fetch(makeFirestoreMediaUploadRequest(), env);
  assert.equal(first.status, 201);
  const initialCommitCount = calls.filter((call) =>
    call.url.endsWith('/documents:commit')).length;
  const retry = await worker.fetch(makeFirestoreMediaUploadRequest(), env);
  assert.equal(retry.status, 200);
  assert.equal((await retry.json()).assetId, (await first.clone().json()).assetId);
  assert.equal(calls.filter((call) =>
    call.url.endsWith('/documents:commit')).length, initialCommitCount);

  const changedBytes = Uint8Array.from(validPngFixture);
  changedBytes[41] ^= 1;
  const changed = await worker.fetch(makeFirestoreMediaUploadRequest({
    bytes: changedBytes,
  }), env);
  assert.equal(changed.status, 409);
  assert.equal(docs.get('_workerState/privateMediaQuota/alice').dailyUploads, 1);
});

test('Firestore private-media concurrent retries publish only one asset and quota charge', async () => {
  const setup = setupFirestoreMediaFetch();
  const env = workerEnv(setup.mockFetch);
  const [first, second] = await Promise.all([
    worker.fetch(makeFirestoreMediaUploadRequest(), env),
    worker.fetch(makeFirestoreMediaUploadRequest(), env),
  ]);
  assert.deepEqual(
    [first.status, second.status].sort(),
    [200, 201],
  );
  const asset = await first.json();
  const retry = await second.json();
  assert.equal(asset.assetId, retry.assetId);
  assert.equal(setup.docs.get('_workerState/privateMediaQuota/alice').dailyUploads, 1);
  assert.equal(
    [...setup.docs.keys()].filter((path) =>
      path.startsWith('couples/c1/mediaPocAssets/')).length,
    2,
  );
});

test('Firestore private-media rejects forged signatures, dishonest hashes, and oversized bodies', async () => {
  const setup = setupFirestoreMediaFetch();
  const env = workerEnv(setup.mockFetch);
  const forged = await worker.fetch(makeFirestoreMediaUploadRequest({
    contentType: 'image/png',
    bytes: Uint8Array.from([0, 1, 2, 3, 4, 5, 6, 7]),
  }), env);
  assert.equal(forged.status, 415);
  const signatureOnly = await worker.fetch(makeFirestoreMediaUploadRequest({
    bytes: Uint8Array.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
      0, 0, 0, 0, 0, 0, 0, 0,
    ]),
  }), env);
  assert.equal(signatureOnly.status, 415);

  const dishonest = await worker.fetch(makeFirestoreMediaUploadRequest({
    checksum: '0'.repeat(64),
  }), env);
  assert.equal(dishonest.status, 422);
  assert.equal(setup.calls.some((call) =>
    call.url.endsWith('/documents:commit')), false);

  const tooLarge = await worker.fetch(makeFirestoreMediaUploadRequest({
    bytes: new Uint8Array(1024 * 1024 + 1).fill(1),
  }), env);
  assert.equal(tooLarge.status, 413);
  assert.equal(setup.calls.some((call) =>
    call.url.endsWith('/documents:commit')), false);
});

test('Firestore private-media rejects invalid, expired, disabled, and revoked identities', async () => {
  const invalid = setupFirestoreMediaFetch();
  const noToken = await worker.fetch(makeFirestoreMediaUploadRequest({
    token: 'not-a-jwt',
  }), workerEnv(invalid.mockFetch));
  assert.equal(noToken.status, 401);

  const expired = await worker.fetch(makeFirestoreMediaUploadRequest({
    token: firebaseToken('alice', {exp: 1}),
  }), workerEnv(invalid.mockFetch));
  assert.equal(expired.status, 401);

  const disabledSetup = setupFirestoreMediaFetch({
    account: {disabled: true, validSince: '0'},
  });
  const disabled = await worker.fetch(
    makeFirestoreMediaUploadRequest(),
    workerEnv(disabledSetup.mockFetch),
  );
  assert.equal(disabled.status, 401);
  assert.equal((await disabled.json()).error, 'session_revoked');

  const revokedSetup = setupFirestoreMediaFetch({
    account: {
      disabled: false,
      validSince: String(Math.floor(Date.now() / 1000) + 1),
    },
  });
  const revoked = await worker.fetch(
    makeFirestoreMediaUploadRequest(),
    workerEnv(revokedSetup.mockFetch),
  );
  assert.equal(revoked.status, 401);
  assert.equal((await revoked.json()).error, 'session_revoked');
});

test('Firestore private-media requires current couple membership and valid purpose', async () => {
  const setup = setupFirestoreMediaFetch();
  const env = workerEnv(setup.mockFetch);
  const wrongPurpose = await worker.fetch(
    makeFirestoreMediaUploadRequest({purpose: 'admin'}),
    env,
  );
  assert.equal(wrongPurpose.status, 400);

  const crossCouple = await worker.fetch(
    makeFirestoreMediaUploadRequest({coupleId: 'c2'}),
    env,
  );
  assert.equal(crossCouple.status, 403);

  setup.docs.set('couples/c1', {memberIds: ['alice', 'carol']});
  setup.docs.set('users/carol', {coupleId: 'c1'});
  const formerPartner = await worker.fetch(
    makeFirestoreMediaUploadRequest({uid: 'bob'}),
    env,
  );
  assert.equal(formerPartner.status, 403);
  assert.equal(setup.calls.some((call) =>
    call.url.endsWith('/documents:commit')), false);
});

test('Firestore private-media enforces per-user request and storage quotas', async () => {
  const rateLimited = setupFirestoreMediaFetch();
  const deniedByRateLimit = await worker.fetch(
    makeFirestoreMediaUploadRequest(),
    workerEnv(rateLimited.mockFetch, {rateLimitSuccess: false}),
  );
  assert.equal(deniedByRateLimit.status, 429);
  assert.equal(rateLimited.calls.some((call) =>
    call.url.endsWith('/documents:commit')), false);

  const overStorage = setupFirestoreMediaFetch();
  overStorage.docs.set('_workerState/privateMediaQuota/alice', {
    storedBytes: 25 * 1024 * 1024,
    day: new Date().toISOString().slice(0, 10),
    dailyBytes: 0,
    dailyUploads: 0,
  });
  const storageDenied = await worker.fetch(
    makeFirestoreMediaUploadRequest(),
    workerEnv(overStorage.mockFetch),
  );
  assert.equal(storageDenied.status, 429);

  const overDailyQuota = setupFirestoreMediaFetch();
  overDailyQuota.docs.set('_workerState/privateMediaQuota/alice', {
    storedBytes: 0,
    day: new Date().toISOString().slice(0, 10),
    dailyBytes: 5 * 1024 * 1024,
    dailyUploads: 0,
  });
  const dailyDenied = await worker.fetch(
    makeFirestoreMediaUploadRequest(),
    workerEnv(overDailyQuota.mockFetch),
  );
  assert.equal(dailyDenied.status, 429);
  assert.equal(overDailyQuota.calls.some((call) =>
    call.url.endsWith('/documents:commit')), false);
});

test('Firestore private-media deletion is owner-only, atomic, and idempotent', async () => {
  const setup = setupFirestoreMediaFetch();
  const env = workerEnv(setup.mockFetch);
  const uploaded = await worker.fetch(makeFirestoreMediaUploadRequest(), env);
  assert.equal(uploaded.status, 201);
  const {assetId, byteCount} = await uploaded.json();
  const assetPath = `couples/c1/mediaPocAssets/${assetId}`;
  const quotaPath = '_workerState/privateMediaQuota/alice';
  const oldQuota = setup.docs.get(quotaPath).storedBytes;

  const notOwner = await worker.fetch(makeFirestoreMediaDeleteRequest({
    uid: 'bob',
    assetId,
  }), env);
  assert.equal(notOwner.status, 403);
  assert.equal(setup.docs.has(assetPath), true);

  const deleted = await worker.fetch(makeFirestoreMediaDeleteRequest({
    assetId,
  }), env);
  assert.equal(deleted.status, 200);
  assert.deepEqual(await deleted.json(), {deleted: true});
  assert.equal(setup.docs.has(assetPath), false);
  assert.equal(setup.docs.has(`${assetPath}/chunks/0`), false);
  assert.equal(setup.docs.get(quotaPath).storedBytes, oldQuota - byteCount);

  const retry = await worker.fetch(makeFirestoreMediaDeleteRequest({
    assetId,
  }), env);
  assert.equal(retry.status, 200);
  assert.deepEqual(await retry.json(), {deleted: true});
  assert.equal(setup.docs.get(quotaPath).storedBytes, oldQuota - byteCount);
});

test('private R2 downloads authorize the current couple and never cache or expose a URL', async () => {
  const {mockFetch, docs} = setupFetch();
  const bucket = makeMediaBucket();
  const env = {...workerEnv(mockFetch), MEDIA_BUCKET: bucket};
  const uploaded = await worker.fetch(makePrivateUploadRequest(), env);
  const {assetId} = await uploaded.json();
  const download = (uid, token = firebaseToken(uid)) =>
    worker.fetch(new Request(
      'https://worker.test/media/object/' + assetId,
      {headers: {authorization: 'Bearer ' + token}},
    ), env);

  const partner = await download('bob');
  assert.equal(partner.status, 200);
  assert.equal(partner.headers.get('cache-control'), 'private, no-store, max-age=0');
  assert.equal(partner.headers.get('content-type'), 'image/png');
  assert.equal(partner.headers.get('accept-ranges'), 'bytes');
  assert.deepEqual(
    [...new Uint8Array(await partner.arrayBuffer())],
    [
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
      0, 0, 0, 0, 0, 0, 0, 0,
    ],
  );
  assert.equal(
    docs.get('_workerState/privateMediaUsage').classB,
    2,
  );
  const range = await worker.fetch(new Request(
    'https://worker.test/media/object/' + assetId,
    {
      headers: {
        authorization: 'Bearer ' + firebaseToken('bob'),
        range: 'bytes=0-3',
      },
    },
  ), env);
  assert.equal(range.status, 206);
  assert.equal(range.headers.get('content-range'), 'bytes 0-3/16');
  assert.equal((await range.arrayBuffer()).byteLength, 4);
  assert.equal(
    docs.get('_workerState/privateMediaUsage').classB,
    3,
  );

  docs.set('users/eve', {coupleId: 'c2'});
  docs.set('couples/c2', {memberIds: ['eve', 'mallory']});
  docs.set('users/mallory', {coupleId: 'c2'});
  assert.equal((await download('eve')).status, 403);

  docs.set('couples/c1', {memberIds: ['alice', 'carol']});
  docs.set('users/carol', {coupleId: 'c1'});
  assert.equal((await download('bob')).status, 403);
  assert.equal((await download('alice')).status, 200);
  assert.equal((await download('alice', 'not-a-token')).status, 401);
  assert.equal(
    (await download('alice', firebaseToken('alice', {exp: 1}))).status,
    401,
  );
});

test('private R2 uploads fail closed at the conservative free-tier operation quota', async () => {
  const {mockFetch, docs} = setupFetch();
  const month = new Date().toISOString().slice(0, 7);
  docs.set('_workerState/privateMediaUsage', {
    storedBytes: 0,
    month,
    classA: 900_000,
    classB: 0,
  });
  const bucket = makeMediaBucket();
  const env = {...workerEnv(mockFetch), MEDIA_BUCKET: bucket};
  const limited = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(limited.status, 429);
  assert.equal((await limited.json()).error, 'free_tier_usage_limit_reached');
  assert.equal(bucket.objects.size, 0);
  assert.equal(docs.get('_workerState/privateMediaUsage').classA, 900_000);
});

test('private R2 downloads fail closed at the conservative Class B quota', async () => {
  const {mockFetch, docs} = setupFetch();
  const month = new Date().toISOString().slice(0, 7);
  docs.set('_workerState/privateMediaUsage', {
    storedBytes: 16,
    month,
    classA: 1,
    classB: 9_000_000,
  });
  const bucket = makeMediaBucket();
  let reads = 0;
  bucket.get = async () => {
    reads++;
    return null;
  };
  const response = await worker.fetch(
    new Request('https://worker.test/media/object/' + 'a'.repeat(64), {
      headers: {authorization: 'Bearer ' + firebaseToken('alice')},
    }),
    {...workerEnv(mockFetch), MEDIA_BUCKET: bucket},
  );
  assert.equal(response.status, 429);
  assert.equal((await response.json()).error, 'free_tier_usage_limit_reached');
  assert.equal(reads, 0);
});

test('private R2 enforces the streamed byte cap beyond the MIME prefix', async () => {
  const {mockFetch, docs} = setupFetch();
  const bucket = makeMediaBucket();
  const body = new Uint8Array(10 * 1024 * 1024 + 1);
  body.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const response = await worker.fetch(
    makePrivateUploadRequest({
      bytes: body,
      extraHeaders: {'content-length': String(10 * 1024 * 1024)},
    }),
    {...workerEnv(mockFetch), MEDIA_BUCKET: bucket},
  );
  assert.equal(response.status, 413);
  assert.equal(bucket.objects.size, 0);
  assert.equal(docs.get('_workerState/privateMediaUsage').storedBytes, 0);
});

test('private R2 upload failures do not leave unaccounted objects or reservations', async () => {
  const {mockFetch, docs} = setupFetch();
  const bucket = makeMediaBucket();
  bucket.put = async () => {
    throw new Error('r2_write_failed');
  };
  const env = {...workerEnv(mockFetch), MEDIA_BUCKET: bucket};
  const failed = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(failed.status, 503);
  assert.equal(bucket.objects.size, 0);
  assert.equal(docs.get('_workerState/privateMediaUsage').storedBytes, 0);

  const mismatch = await worker.fetch(
    makePrivateUploadRequest({
      uploadId: '22345678-1234-4234-8234-123456789abc',
      extraHeaders: {'content-length': '15'},
    }),
    {...workerEnv(mockFetch), MEDIA_BUCKET: makeMediaBucket()},
  );
  assert.equal(mismatch.status, 400);
  assert.equal(docs.get('_workerState/privateMediaUsage').storedBytes, 0);

  const uncertainSetup = setupFetch();
  const uncertainDocs = uncertainSetup.docs;
  const uncertainBucket = makeMediaBucket();
  const head = uncertainBucket.head.bind(uncertainBucket);
  let headCalls = 0;
  uncertainBucket.head = async (key) => {
    headCalls++;
    if (headCalls > 1) throw new Error('r2_head_unavailable');
    return head(key);
  };
  uncertainBucket.put = async () => {
    throw new Error('r2_write_outcome_unknown');
  };
  const uncertain = await worker.fetch(
    makePrivateUploadRequest(),
    {...workerEnv(uncertainSetup.mockFetch), MEDIA_BUCKET: uncertainBucket},
  );
  assert.equal(uncertain.status, 503);
  assert.equal(uncertainDocs.get('_workerState/privateMediaUsage').storedBytes, 16);
});

test('private R2 blocks revoked accounts and rejects malformed or oversized uploads', async () => {
  const {mockFetch} = setupFetch({
    account: {disabled: true, validSince: '0'},
  });
  const bucket = makeMediaBucket();
  const env = {...workerEnv(mockFetch), MEDIA_BUCKET: bucket};
  const disabled = await worker.fetch(makePrivateUploadRequest(), env);
  assert.equal(disabled.status, 401);
  assert.equal((await disabled.json()).error, 'session_revoked');
  assert.equal(bucket.objects.size, 0);

  const healthy = setupFetch();
  const healthyEnv = {...workerEnv(healthy.mockFetch), MEDIA_BUCKET: bucket};
  const fakeImage = await worker.fetch(
    makePrivateUploadRequest({
      contentType: 'image/jpeg',
      bytes: Uint8Array.from([
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        0, 0, 0, 0, 0, 0, 0, 0,
      ]),
    }),
    healthyEnv,
  );
  assert.equal(fakeImage.status, 415);

  const oversized = await worker.fetch(
    makePrivateUploadRequest({
      extraHeaders: {'content-length': String(10 * 1024 * 1024 + 1)},
    }),
    healthyEnv,
  );
  assert.equal(oversized.status, 413);

  const revokedSetup = setupFetch({
    account: {disabled: false, validSince: String(Math.floor(Date.now() / 1000) + 1)},
  });
  const revokedEnv = {...workerEnv(revokedSetup.mockFetch), MEDIA_BUCKET: bucket};
  const revoked = await worker.fetch(
    makePrivateUploadRequest(),
    revokedEnv,
  );
  assert.equal(revoked.status, 401);
  assert.equal((await revoked.json()).error, 'session_revoked');

  const limitedEnv = {
    ...workerEnv(healthy.mockFetch, {rateLimitSuccess: false}),
    MEDIA_BUCKET: bucket,
  };
  const limited = await worker.fetch(
    makePrivateUploadRequest({uploadId: '22345678-1234-4234-8234-123456789abc'}),
    limitedEnv,
  );
  assert.equal(limited.status, 429);
});

test('rate limit rejects signing and retries retain the same asset identifier', async () => {
  const limited = setupFetch();
  const rejected = await worker.fetch(
    makeUploadRequest(),
    workerEnv(limited.mockFetch, {rateLimitSuccess: false}),
  );
  assert.equal(rejected.status, 429);
  const retry = setupFetch();
  const first = await worker.fetch(
    makeUploadRequest(),
    workerEnv(retry.mockFetch),
  );
  const second = await worker.fetch(
    makeUploadRequest(),
    workerEnv(retry.mockFetch),
  );
  const firstResult = await first.json();
  const secondResult = await second.json();
  assert.equal(first.status, 200);
  assert.equal(second.status, 200);
  assert.equal(
    firstResult.publicId,
    secondResult.publicId,
  );
});

test('media deletion remains unavailable and cannot reach Cloudinary', async () => {
  const invalid = setupFetch();

  const unsupportedRoute = await worker.fetch(
    new Request('https://worker.test/media/delete', {
      method: 'POST',
      headers: {authorization: 'Bearer ' + firebaseToken('alice')},
    }),
    workerEnv(invalid.mockFetch),
  );
  assert.equal(unsupportedRoute.status, 404);
  assert.equal(invalid.calls.some((call) => call.url.includes('/destroy')), false);
});

test('delivery verifies the committed event and creates one unread record', async () => {
  const {mockFetch, docs, calls, notificationId} = setupFetch();
  const response = await worker.fetch(
    makeRequest(),
    workerEnv(mockFetch),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {status: 'sent'});
  const record = docs.get(`users/bob/notifications/${notificationId}`);
  assert.equal(record.title, 'Alice');
  assert.equal(record.body, 'Hello partner');
  assert.equal(record.readAt, null);
  assert.equal(record.deliveryState, 'sent');
  const fcmRequest = calls.find((call) =>
    call.url.startsWith('https://fcm.googleapis.com/'),
  );
  assert.ok(fcmRequest);
  const message = JSON.parse(fcmRequest.options.body).message;
  assert.equal(message.notification.body, 'Hello partner');
  assert.equal(message.android.notification.channel_id, 'ourly_partner');
  assert.equal(message.data.recipientUid, 'bob');
  assert.equal(message.data.notificationId, notificationId);
  assert.equal(calls.filter((call) =>
    call.url.startsWith('https://fcm.googleapis.com/'),
  ).length, 1);
});

test('duplicate delivery does not send a second push', async () => {
  const {mockFetch, calls} = setupFetch();
  assert.equal((await worker.fetch(makeRequest(), workerEnv(mockFetch))).status, 200);
  const countBefore = calls.filter((call) =>
    call.url.startsWith('https://fcm.googleapis.com/'),
  ).length;
  const duplicate = await worker.fetch(makeRequest(), workerEnv(mockFetch));
  assert.deepEqual(await duplicate.json(), {status: 'duplicate'});
  assert.equal(
    calls.filter((call) => call.url.startsWith('https://fcm.googleapis.com/')).length,
    countBefore,
  );
});

test('forged authors, strangers, invalid routes, and muted preferences do not send', async () => {
  const forged = setupFetch({senderId: 'bob'});
  const forgedResponse = await worker.fetch(
    makeRequest(),
    workerEnv(forged.mockFetch),
  );
  assert.equal(forgedResponse.status, 403);

  const stranger = setupFetch();
  const strangerResponse = await worker.fetch(
    makeRequest('eve'),
    workerEnv(stranger.mockFetch),
  );
  assert.equal(strangerResponse.status, 403);

  const muted = setupFetch({preferences: {'New Messages': false}});
  const mutedResponse = await worker.fetch(
    makeRequest(),
    workerEnv(muted.mockFetch),
  );
  assert.deepEqual(await mutedResponse.json(), {status: 'preference_disabled'});
  assert.equal(
    muted.calls.some((call) => call.url.startsWith('https://fcm.googleapis.com/')),
    false,
  );
  assert.equal(
    (await worker.fetch(
      makeRequest('alice', {coupleId: '../users', kind: 'messages', documentId: 'm1'}),
      workerEnv(muted.mockFetch),
    )).status,
    400,
  );
});

test('hidden previews stay private and missing tokens still create unread records', async () => {
  const hidden = setupFetch({preferences: {'Message Previews': false}});
  const hiddenResponse = await worker.fetch(
    makeRequest(),
    workerEnv(hidden.mockFetch),
  );
  assert.equal(hiddenResponse.status, 200);
  const hiddenPush = hidden.calls.find((call) =>
    call.url.startsWith('https://fcm.googleapis.com/'),
  );
  assert.ok(hiddenPush);
  assert.equal(
    JSON.parse(hiddenPush.options.body).message.notification.body,
    'Open Ourly to read your partner’s message.',
  );
  assert.equal(
    JSON.stringify(JSON.parse(hiddenPush.options.body)).includes('Hello partner'),
    false,
  );

  const noTokens = setupFetch({tokens: []});
  const noTokenResponse = await worker.fetch(
    makeRequest(),
    workerEnv(noTokens.mockFetch),
  );
  assert.deepEqual(await noTokenResponse.json(), {
    status: 'recorded_without_push_token',
  });
  const notificationId = createHash('sha256')
    .update('couples/c1/messages/m1')
    .digest('hex');
  const record = noTokens.docs.get(`users/bob/notifications/${notificationId}`);
  assert.equal(record.readAt, null);
  assert.equal(record.deliveryState, 'skipped');
  assert.equal(
    noTokens.calls.some((call) => call.url.startsWith('https://fcm.googleapis.com/')),
    false,
  );
});

test('class plan delivery uses the class-reminder preference and event source', async () => {
  const plan = setupFetch({
    kind: 'plans',
    eventData: {title: 'Exam day', category: 'Class'},
    preferences: {'Class Reminders': false},
  });
  const muted = await worker.fetch(
    makeRequest('alice', {coupleId: 'c1', kind: 'plans', documentId: 'm1'}),
    workerEnv(plan.mockFetch),
  );
  assert.deepEqual(await muted.json(), {status: 'preference_disabled'});
  assert.equal(
    plan.calls.some((call) => call.url.startsWith('https://fcm.googleapis.com/')),
    false,
  );

  const enabled = setupFetch({
    kind: 'plans',
    eventData: {title: 'Study together', category: 'Class'},
  });
  const delivered = await worker.fetch(
    makeRequest('alice', {coupleId: 'c1', kind: 'plans', documentId: 'm1'}),
    workerEnv(enabled.mockFetch),
  );
  assert.deepEqual(await delivered.json(), {status: 'sent'});
  const push = enabled.calls.find((call) =>
    call.url.startsWith('https://fcm.googleapis.com/'),
  );
  assert.equal(
    JSON.parse(push.options.body).message.notification.body,
    'Study together',
  );
});

test('missing or forged Firebase credentials are rejected before delivery', async () => {
  const {mockFetch, calls} = setupFetch();
  const unauthenticated = await worker.fetch(
    new Request('https://worker.test/deliver', {method: 'POST', body: '{}'}),
    workerEnv(mockFetch),
  );
  assert.equal(unauthenticated.status, 401);
  const badToken = await worker.fetch(
    new Request('https://worker.test/deliver', {
      method: 'POST',
      headers: {authorization: 'Bearer invalid.token.value'},
      body: JSON.stringify({coupleId: 'c1', kind: 'messages', documentId: 'm1'}),
    }),
    workerEnv(mockFetch),
  );
  assert.equal(badToken.status, 401);
  assert.equal(
    calls.some((call) => call.url.startsWith('https://fcm.googleapis.com/')),
    false,
  );
});
