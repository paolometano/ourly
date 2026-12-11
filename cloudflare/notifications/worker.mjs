const TOKEN_ISSUER = 'https://securetoken.google.com/';
const FIREBASE_KEYS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const FIRESTORE_SCOPE = 'https://www.googleapis.com/auth/datastore';
const LEASE_MS = 120_000;
const EVENT_MAX_AGE_MS = 24 * 60 * 60 * 1000;
const KIND_SET = new Set(['messages', 'plans', 'notes', 'memories']);
const MEDIA_PURPOSES = new Set(['chat', 'memory', 'bucket', 'profile']);
const PRIVATE_MEDIA_PURPOSES = new Set([
  'chat',
  'memory',
  'notes',
  'bucket',
  'profile',
]);
const FIRESTORE_PRIVATE_MEDIA_PURPOSES = new Set([
  'memory',
  'notes',
  'bucket',
]);
const FIRESTORE_MEDIA_MAX_BYTES = 1024 * 1024;
const FIRESTORE_MEDIA_CHUNK_BYTES = 256 * 1024;
const FIRESTORE_MEDIA_USER_STORAGE_BYTES = 25 * 1024 * 1024;
const FIRESTORE_MEDIA_USER_DAILY_BYTES = 5 * 1024 * 1024;
const FIRESTORE_MEDIA_CHUNK_COUNT = Math.ceil(
  FIRESTORE_MEDIA_MAX_BYTES / FIRESTORE_MEDIA_CHUNK_BYTES,
);
const PRIVATE_MEDIA_LIMITS = {
  image: 10 * 1024 * 1024,
  video: 50 * 1024 * 1024,
  audio: 50 * 1024 * 1024,
};
const R2_FREE_LIMITS = {
  storedBytes: 9_000_000_000,
  classA: 900_000,
  classB: 9_000_000,
};
const MEDIA_RULES = {
  image: {
    preset: 'ourly_signed_image',
    resourceType: 'image',
    maxFileSize: 10 * 1024 * 1024,
    allowedFormats: ['jpg', 'jpeg', 'png', 'webp', 'gif'],
  },
  video: {
    preset: 'ourly_signed_video',
    resourceType: 'video',
    maxFileSize: 50 * 1024 * 1024,
    allowedFormats: ['mp4', 'mov', 'webm', '3gp'],
  },
  audio: {
    preset: 'ourly_signed_audio',
    resourceType: 'video',
    maxFileSize: 50 * 1024 * 1024,
    allowedFormats: ['m4a', 'mp3', 'wav', 'aac', 'mp4'],
  },
};
const CATEGORIES = {
  messages: 'New Messages',
  plans: 'Plan Reminders',
  notes: 'Note Alerts',
  memories: 'Shared Memories',
};

let keyCache = {expiresAt: 0, keys: []};
let googleTokenCache = {expiresAt: 0, token: null};

function response(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  });
}

const CORS_METHODS = 'GET, POST, OPTIONS';
const CORS_HEADERS =
  'Authorization, Content-Type, X-Media-Purpose, X-Media-Couple-Id, X-Media-Type, X-Media-Upload-Id';
const CORS_HEADER_SET = new Set([
  'authorization',
  'content-type',
  'x-media-purpose',
  'x-media-couple-id',
  'x-media-type',
  'x-media-upload-id',
]);

function allowedOrigin(origin, env) {
  if (!origin || origin === 'null') return false;
  try {
    const parsed = new URL(origin);
    if (
      parsed.origin === origin &&
      parsed.protocol === 'http:' &&
      parsed.hostname === 'localhost' &&
      (!parsed.port || (Number(parsed.port) >= 1 && Number(parsed.port) <= 65535))
    ) {
      return true;
    }
  } catch {
    return false;
  }

  const firebaseHostingOrigins = new Set([
    `https://${env.FIREBASE_PROJECT_ID}.web.app`,
    `https://${env.FIREBASE_PROJECT_ID}.firebaseapp.com`,
  ]);
  if (firebaseHostingOrigins.has(origin)) return true;

  return String(env.CORS_ALLOWED_ORIGINS || '')
    .split(',')
    .map((value) => value.trim())
    .filter(Boolean)
    .some((configuredOrigin) => {
      try {
        return new URL(configuredOrigin).origin === origin &&
          configuredOrigin === new URL(configuredOrigin).origin;
      } catch {
        return false;
      }
    });
}

function corsResponse(request, env, result) {
  const headers = new Headers(result.headers);
  headers.append('Vary', 'Origin');
  const origin = request.headers.get('origin');
  if (allowedOrigin(origin, env)) {
    headers.set('Access-Control-Allow-Origin', origin);
    headers.set('Access-Control-Allow-Methods', CORS_METHODS);
    headers.set('Access-Control-Allow-Headers', CORS_HEADERS);
  }
  return new Response(result.body, {
    status: result.status,
    statusText: result.statusText,
    headers,
  });
}

function preflight(request, env) {
  const result = new Response(null, {status: 204});
  const origin = request.headers.get('origin');
  const method = request.headers.get('access-control-request-method');
  const requestedHeaders = (request.headers.get('access-control-request-headers') || '')
    .split(',')
    .map((header) => header.trim().toLowerCase())
    .filter(Boolean);
  const validHeaders = requestedHeaders.every((header) => CORS_HEADER_SET.has(header));
  const allowed = allowedOrigin(origin, env);
  const status = allowed && ['GET', 'POST'].includes(method) && validHeaders
    ? 204
    : 403;
  return corsResponse(
    request,
    env,
    status === 204 ? result : response(status, {error: 'cors_preflight_denied'}),
  );
}

async function readRequestBody(request, limit) {
  const declaredLength = Number(request.headers.get('content-length'));
  if (Number.isFinite(declaredLength) && declaredLength > limit) return null;
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  while (true) {
    const {done, value} = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder('utf-8', {fatal: true}).decode(bytes);
}

function firestoreTimestamp(date) {
  return {__timestamp: date.toISOString()};
}

function decodeBase64Url(value) {
  const normalized = value.replace(/-/g, '+').replace(/_/g, '/');
  const binary = atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, '='));
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

function encodeBase64Url(value) {
  const bytes = typeof value === 'string'
    ? new TextEncoder().encode(value)
    : value instanceof ArrayBuffer
      ? new Uint8Array(value)
      : value;
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function parseJwt(token) {
  const parts = token.split('.');
  if (parts.length !== 3) throw new Error('invalid_token');
  try {
    return {
      header: JSON.parse(new TextDecoder().decode(decodeBase64Url(parts[0]))),
      claims: JSON.parse(new TextDecoder().decode(decodeBase64Url(parts[1]))),
      signature: decodeBase64Url(parts[2]),
      signedContent: new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
    };
  } catch {
    throw new Error('invalid_token');
  }
}

async function firebaseKeys(fetcher, forceRefresh = false) {
  const now = Date.now();
  if (!forceRefresh && keyCache.expiresAt > now && keyCache.keys.length) {
    return keyCache.keys;
  }
  const result = await fetcher(FIREBASE_KEYS_URL);
  if (!result.ok) throw new Error('firebase_keys_unavailable');
  const body = await result.json();
  if (!Array.isArray(body.keys)) throw new Error('firebase_keys_invalid');
  keyCache = {expiresAt: now + 30 * 60 * 1000, keys: body.keys};
  return keyCache.keys;
}

export async function verifyFirebaseIdToken(token, projectId, fetcher = fetch) {
  if (typeof token !== 'string' || !projectId) throw new Error('invalid_token');
  const parsed = parseJwt(token);
  if (parsed.header.alg !== 'RS256' || typeof parsed.header.kid !== 'string') {
    throw new Error('invalid_token');
  }
  let keys = await firebaseKeys(fetcher);
  let jwk = keys.find((key) => key.kid === parsed.header.kid);
  if (!jwk) {
    keys = await firebaseKeys(fetcher, true);
    jwk = keys.find((key) => key.kid === parsed.header.kid);
  }
  if (!jwk || jwk.kty !== 'RSA' || jwk.use !== 'sig') {
    throw new Error('invalid_token');
  }
  const publicKey = await crypto.subtle.importKey(
    'jwk',
    jwk,
    {name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256'},
    false,
    ['verify'],
  );
  const signatureValid = await crypto.subtle.verify(
    'RSASSA-PKCS1-v1_5',
    publicKey,
    parsed.signature,
    parsed.signedContent,
  );
  if (!signatureValid) throw new Error('invalid_token');

  const claims = parsed.claims;
  const now = Math.floor(Date.now() / 1000);
  if (
    claims.aud !== projectId ||
    claims.iss !== `${TOKEN_ISSUER}${projectId}` ||
    typeof claims.sub !== 'string' ||
    claims.sub.length === 0 ||
    claims.sub.length > 128 ||
    !Number.isFinite(claims.exp) ||
    claims.exp <= now ||
    !Number.isFinite(claims.iat) ||
    claims.iat < now - 60 * 60 - 60 ||
    claims.iat > now + 60 ||
    !Number.isFinite(claims.auth_time) ||
    claims.auth_time > now + 60 ||
    claims.auth_time > claims.iat + 60 ||
    claims.exp <= claims.iat ||
    claims.exp > claims.iat + 60 * 60 + 60
  ) {
    throw new Error('invalid_token');
  }
  return {uid: claims.sub, claims};
}

function pemBytes(pem) {
  const encoded = pem
    .replace(/\\n/g, '\n')
    .replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, '');
  return decodeBase64Url(
    encoded.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, ''),
  );
}

async function serviceAccountToken(env, fetcher) {
  const now = Date.now();
  if (googleTokenCache.token && googleTokenCache.expiresAt > now + 60_000) {
    return googleTokenCache.token;
  }
  const email = env.GOOGLE_SERVICE_ACCOUNT_EMAIL;
  const privateKeyPem = env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY;
  if (!email || !privateKeyPem) throw new Error('service_account_unconfigured');
  const privateKey = await crypto.subtle.importKey(
    'pkcs8',
    pemBytes(privateKeyPem),
    {name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256'},
    false,
    ['sign'],
  );
  const issuedAt = Math.floor(now / 1000);
  const assertion = [
    encodeBase64Url(JSON.stringify({alg: 'RS256', typ: 'JWT'})),
    encodeBase64Url(JSON.stringify({
      iss: email,
      scope: `${FIRESTORE_SCOPE} ${FCM_SCOPE}`,
      aud: GOOGLE_TOKEN_URL,
      iat: issuedAt,
      exp: issuedAt + 3600,
    })),
  ].join('.');
  const signature = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    privateKey,
    new TextEncoder().encode(assertion),
  );
  const exchange = await fetcher(GOOGLE_TOKEN_URL, {
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${assertion}.${encodeBase64Url(signature)}`,
    }),
  });
  if (!exchange.ok) throw new Error('service_account_auth_failed');
  const result = await exchange.json();
  if (typeof result.access_token !== 'string' || !Number.isFinite(result.expires_in)) {
    throw new Error('service_account_auth_invalid');
  }
  googleTokenCache = {
    token: result.access_token,
    expiresAt: now + result.expires_in * 1000,
  };
  return result.access_token;
}

function firestoreValue(value) {
  if ('stringValue' in value) return value.stringValue;
  if ('booleanValue' in value) return value.booleanValue;
  if ('integerValue' in value) return Number(value.integerValue);
  if ('doubleValue' in value) return value.doubleValue;
  if ('timestampValue' in value) return value.timestampValue;
  if ('nullValue' in value) return null;
  if ('arrayValue' in value) {
    return (value.arrayValue.values || []).map(firestoreValue);
  }
  if ('mapValue' in value) return firestoreFields(value.mapValue.fields || {});
  return undefined;
}

function firestoreFields(fields = {}) {
  return Object.fromEntries(
    Object.entries(fields).map(([key, value]) => [key, firestoreValue(value)]),
  );
}

function toFirestoreValue(value) {
  if (value && typeof value.bytesValue === 'string') {
    return {bytesValue: value.bytesValue};
  }
  if (value && typeof value === 'object' && typeof value.__timestamp === 'string') {
    return {timestampValue: value.__timestamp};
  }
  if (value === null) return {nullValue: null};
  if (typeof value === 'string') return {stringValue: value};
  if (typeof value === 'boolean') return {booleanValue: value};
  if (typeof value === 'number' && Number.isInteger(value)) {
    return {integerValue: String(value)};
  }
  if (typeof value === 'number') return {doubleValue: value};
  if (Array.isArray(value)) {
    return {arrayValue: {values: value.map(toFirestoreValue)}};
  }
  if (value && typeof value === 'object') {
    return {mapValue: {fields: firestoreEncodeFields(value)}};
  }
  throw new Error('unsupported_firestore_value');
}

function firestoreEncodeFields(fields) {
  return Object.fromEntries(
    Object.entries(fields).map(([key, value]) => [key, toFirestoreValue(value)]),
  );
}

function documentUrl(projectId, path) {
  return `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents/${path
    .split('/')
    .map(encodeURIComponent)
    .join('/')}`;
}

async function getDocument(fetcher, projectId, path, accessToken) {
  const result = await fetcher(documentUrl(projectId, path), {
    headers: {authorization: `Bearer ${accessToken}`},
  });
  if (result.status === 404) return null;
  if (!result.ok) throw new Error('firestore_read_failed');
  const body = await result.json();
  return {
    name: body.name,
    updateTime: body.updateTime,
    data: firestoreFields(body.fields),
  };
}

async function changePrivateMediaUsage(
  env,
  fetcher,
  {storedBytes = 0, classA = 0, classB = 0},
) {
  const projectId = env.FIREBASE_PROJECT_ID;
  const path = '_workerState/privateMediaUsage';
  const accessToken = await serviceAccountToken(env, fetcher);
  const month = new Date().toISOString().slice(0, 7);
  for (let attempt = 0; attempt < 6; attempt++) {
    const current = await getDocument(fetcher, projectId, path, accessToken);
    const previous = current?.data || {};
    const next = {
      storedBytes: Math.max(
        0,
        Number(previous.storedBytes || 0) + storedBytes,
      ),
      month,
      classA: (previous.month === month ? Number(previous.classA || 0) : 0) + classA,
      classB: (previous.month === month ? Number(previous.classB || 0) : 0) + classB,
    };
    if (
      next.storedBytes > R2_FREE_LIMITS.storedBytes ||
      next.classA > R2_FREE_LIMITS.classA ||
      next.classB > R2_FREE_LIMITS.classB
    ) {
      return false;
    }
    const write = {
      update: {
        name: `projects/${projectId}/databases/(default)/documents/${path}`,
        fields: firestoreEncodeFields(next),
      },
      currentDocument: current
        ? {updateTime: current.updateTime}
        : {exists: false},
    };
    if (await commitWrite(fetcher, projectId, accessToken, write)) return true;
  }
  throw new Error('private_media_usage_contention');
}

function privateMediaResponse(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'private, no-store, max-age=0',
      pragma: 'no-cache',
      vary: 'Authorization',
      'x-content-type-options': 'nosniff',
    },
  });
}

async function activeFirebaseAccount(token, identity, env, fetcher) {
  const apiKey = env.FIREBASE_WEB_API_KEY;
  if (!apiKey) throw new Error('firebase_auth_status_not_configured');
  const result = await fetcher(
    `https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${encodeURIComponent(apiKey)}`,
    {
      method: 'POST',
      headers: {'content-type': 'application/json'},
      body: JSON.stringify({idToken: token}),
    },
  );
  if (result.status === 400 || result.status === 401 || result.status === 403) {
    return false;
  }
  if (!result.ok) throw new Error('firebase_auth_status_unavailable');
  const body = await result.json();
  const account = Array.isArray(body.users)
    ? body.users.find((user) => user.localId === identity.uid)
    : null;
  if (!account || account.disabled === true) return false;
  const validSince = Number(account.validSince || 0);
  return Number.isFinite(validSince) && identity.claims.auth_time > validSince;
}

async function activeCoupleForUser(
  uid,
  coupleId,
  projectId,
  env,
  fetcher,
) {
  if (!coupleId || !/^[A-Za-z0-9_-]{1,128}$/.test(coupleId)) return null;
  const accessToken = await serviceAccountToken(env, fetcher);
  const user = await getDocument(fetcher, projectId, `users/${uid}`, accessToken);
  const couple = await getDocument(
    fetcher,
    projectId,
    `couples/${coupleId}`,
    accessToken,
  );
  const members = couple?.data.memberIds;
  if (
    !user ||
    user.data.coupleId !== coupleId ||
    !Array.isArray(members) ||
    members.length !== 2 ||
    !members.includes(uid)
  ) {
    return null;
  }
  const partnerUid = members.find((memberId) => memberId !== uid);
  const partner = await getDocument(
    fetcher,
    projectId,
    `users/${partnerUid}`,
    accessToken,
  );
  if (!partner || partner.data.coupleId !== coupleId) return null;
  return {user, couple, partner, memberIds: members};
}

async function authorizeMediaIntent(
  identity,
  purpose,
  coupleId,
  projectId,
  env,
  fetcher,
) {
  const accessToken = await serviceAccountToken(env, fetcher);
  const user = await getDocument(
    fetcher,
    projectId,
    `users/${identity.uid}`,
    accessToken,
  );
  if (!user) return null;
  if (purpose === 'profile') {
    const currentCoupleId =
      typeof user.data.coupleId === 'string' ? user.data.coupleId : '';
    if (currentCoupleId && !await activeCoupleForUser(
      identity.uid,
      currentCoupleId,
      projectId,
      env,
      fetcher,
    )) {
      return null;
    }
    return {coupleId: currentCoupleId};
  }
  if (!PRIVATE_MEDIA_PURPOSES.has(purpose)) return null;
  const couple = await activeCoupleForUser(
    identity.uid,
    coupleId,
    projectId,
    env,
    fetcher,
  );
  if (!couple) return null;
  return {coupleId, memberIds: couple.memberIds};
}

function validPrivateMediaType(contentType, mediaType) {
  const formats = {
    image: new Set(['image/jpeg', 'image/png', 'image/webp']),
    video: new Set([
      'video/mp4',
      'video/quicktime',
      'video/webm',
      'video/3gpp',
    ]),
    audio: new Set([
      'audio/mp4',
      'audio/mpeg',
      'audio/wav',
      'audio/aac',
      'audio/aacp',
    ]),
  };
  return formats[mediaType]?.has(contentType) === true;
}

function validMediaSignature(bytes, contentType) {
  const ascii = (start, end) =>
    String.fromCharCode(...bytes.subarray(start, end));
  const starts = (...values) =>
    values.every((value, index) => bytes[index] === value);
  if (contentType === 'image/jpeg') return starts(0xff, 0xd8, 0xff);
  if (contentType === 'image/png') {
    return starts(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a);
  }
  if (contentType === 'image/webp') {
    return ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WEBP';
  }
  if (contentType === 'video/webm') return starts(0x1a, 0x45, 0xdf, 0xa3);
  if (contentType === 'video/mp4' || contentType === 'audio/mp4') {
    return ascii(4, 8) === 'ftyp';
  }
  if (contentType === 'video/quicktime') {
    return ascii(4, 8) === 'ftyp' && ascii(8, 12) === 'qt  ';
  }
  if (contentType === 'video/3gpp') {
    return ascii(4, 8) === 'ftyp' &&
      ['3gp', '3g2'].some((brand) => ascii(8, 11) === brand);
  }
  if (contentType === 'audio/mpeg') {
    return ascii(0, 3) === 'ID3' || (bytes[0] === 0xff && (bytes[1] & 0xe0) === 0xe0);
  }
  if (contentType === 'audio/wav') {
    return ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WAVE';
  }
  if (contentType === 'audio/aac' || contentType === 'audio/aacp') {
    return bytes[0] === 0xff && (bytes[1] & 0xf6) === 0xf0;
  }
  return false;
}

async function readMediaPrefix(reader, length) {
  const chunks = [];
  let size = 0;
  while (size < length) {
    const {done, value} = await reader.read();
    if (done) break;
    const needed = length - size;
    chunks.push(value.subarray(0, needed));
    size += Math.min(value.byteLength, needed);
    if (value.byteLength > needed) {
      const prefix = new Uint8Array(size);
      let offset = 0;
      for (const chunk of chunks) {
        prefix.set(chunk, offset);
        offset += chunk.byteLength;
      }
      return {prefix, remainder: value.subarray(needed)};
    }
  }
  const prefix = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    prefix.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return {prefix, remainder: null};
}

function limitedMediaStream(prefix, remainder, reader, maxBytes, declaredBytes) {
  let prefixPending = true;
  let remainderPending = remainder !== null;
  let total = prefix.byteLength;
  return new ReadableStream({
    async pull(controller) {
      if (prefixPending) {
        prefixPending = false;
        controller.enqueue(prefix);
        return;
      }
      if (remainderPending) {
        remainderPending = false;
        total += remainder.byteLength;
        if (total > maxBytes) {
          controller.error(new Error('media_file_too_large'));
          return;
        }
        controller.enqueue(remainder);
        return;
      }
      try {
        const {done, value} = await reader.read();
        if (done) {
          if (declaredBytes !== null && declaredBytes !== total) {
            controller.error(new Error('media_size_mismatch'));
            return;
          }
          controller.close();
          return;
        }
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel();
          controller.error(new Error('media_file_too_large'));
          return;
        }
        controller.enqueue(value);
      } catch (error) {
        controller.error(error);
      }
    },
    cancel(reason) {
      return reader.cancel(reason);
    },
  });
}

async function mediaRateLimit(limiter, uid, errorCode) {
  if (!limiter || typeof limiter.limit !== 'function') {
    return privateMediaResponse(503, {error: 'private_media_not_configured'});
  }
  try {
    const result = await limiter.limit({key: uid});
    if (!result.success) {
      return privateMediaResponse(429, {error: errorCode});
    }
  } catch {
    return privateMediaResponse(503, {error: 'private_media_unavailable'});
  }
  return null;
}

async function authenticateMediaRequest(request, env, fetcher) {
  const match = /^Bearer\s+(.+)$/i.exec(
    request.headers.get('authorization') || '',
  );
  if (!match) {
    return {error: privateMediaResponse(401, {error: 'unauthenticated'})};
  }
  let identity;
  try {
    identity = await verifyFirebaseIdToken(
      match[1],
      env.FIREBASE_PROJECT_ID,
      fetcher,
    );
  } catch {
    return {error: privateMediaResponse(401, {error: 'invalid_authentication'})};
  }
  try {
    if (!await activeFirebaseAccount(match[1], identity, env, fetcher)) {
      return {error: privateMediaResponse(401, {error: 'session_revoked'})};
    }
  } catch (error) {
    console.error('Ourly media session verification failed:', error.message);
    return {
      error: privateMediaResponse(503, {error: 'session_verification_unavailable'}),
    };
  }
  return {identity, token: match[1]};
}

async function uploadPrivateMedia(request, env, fetcher) {
  const authenticated = await authenticateMediaRequest(request, env, fetcher);
  if (authenticated.error) return authenticated.error;
  const {identity} = authenticated;
  const rateLimited = await mediaRateLimit(
    env.MEDIA_UPLOAD_LIMITER,
    identity.uid,
    'upload_rate_limited',
  );
  if (rateLimited) return rateLimited;

  const purpose = request.headers.get('x-media-purpose') || '';
  const coupleId = request.headers.get('x-media-couple-id') || '';
  const mediaType = request.headers.get('x-media-type') || '';
  const uploadId = request.headers.get('x-media-upload-id') || '';
  const contentType = (request.headers.get('content-type') || '')
    .toLowerCase()
    .split(';')[0]
    .trim();
  const limit = PRIVATE_MEDIA_LIMITS[mediaType];
  const declaredBytesHeader = request.headers.get('content-length');
  const declaredBytes = declaredBytesHeader === null
    ? null
    : Number(declaredBytesHeader);
  if (
    limit &&
    Number.isSafeInteger(declaredBytes) &&
    declaredBytes > limit
  ) {
    return privateMediaResponse(413, {error: 'media_file_too_large'});
  }
  if (
    !PRIVATE_MEDIA_PURPOSES.has(purpose) ||
    (purpose === 'profile'
      ? coupleId !== ''
      : !/^[A-Za-z0-9_-]{1,128}$/.test(coupleId)) ||
    !limit ||
    (purpose === 'profile' && mediaType !== 'image') ||
    !validPrivateMediaType(contentType, mediaType) ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(uploadId) ||
    declaredBytes === null ||
    !Number.isSafeInteger(declaredBytes) ||
    declaredBytes < 1 ||
    request.headers.has('content-encoding') ||
    !request.body
  ) {
    return privateMediaResponse(400, {error: 'invalid_media_request'});
  }

  let authorized;
  try {
    authorized = await authorizeMediaIntent(
      identity,
      purpose,
      coupleId,
      env.FIREBASE_PROJECT_ID,
      env,
      fetcher,
    );
  } catch (error) {
    console.error('Private media membership check failed:', error.message);
    return privateMediaResponse(503, {error: 'media_authorization_unavailable'});
  }
  if (!authorized) {
    return privateMediaResponse(403, {error: 'media_access_denied'});
  }
  const bucket = env.MEDIA_BUCKET;
  if (!bucket || typeof bucket.put !== 'function' || typeof bucket.head !== 'function') {
    return privateMediaResponse(503, {error: 'private_media_not_configured'});
  }

  const objectId = await sha256Hex(
    `${identity.uid}:${purpose}:${authorized.coupleId}:${uploadId}`,
  );
  const key = `private/${objectId}`;
  const customMetadata = {
    ownerUid: identity.uid,
    purpose,
    coupleId: authorized.coupleId,
    mediaType,
    uploadId,
  };
  const reader = request.body.getReader();
  let prefix;
  let remainder;
  try {
    ({prefix, remainder} = await readMediaPrefix(reader, 16));
  } catch {
    return privateMediaResponse(400, {error: 'invalid_media_body'});
  }
  if (!prefix.byteLength || !validMediaSignature(prefix, contentType)) {
    await reader.cancel();
    return privateMediaResponse(415, {error: 'media_signature_mismatch'});
  }
  try {
    if (!await changePrivateMediaUsage(env, fetcher, {classB: 1})) {
      await reader.cancel();
      return privateMediaResponse(429, {error: 'free_tier_usage_limit_reached'});
    }
  } catch (error) {
    await reader.cancel();
    console.error('Private media quota check failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_quota_unavailable'});
  }
  let existing;
  try {
    existing = await bucket.head(key);
  } catch (error) {
    await reader.cancel();
    console.error('Private media metadata lookup failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_unavailable'});
  }
  if (existing) {
    const old = existing.customMetadata || {};
    if (
      old.ownerUid === identity.uid &&
      old.purpose === purpose &&
      old.coupleId === authorized.coupleId &&
      old.mediaType === mediaType &&
      old.uploadId === uploadId
    ) {
      await reader.cancel();
      return privateMediaResponse(200, {
        assetId: objectId,
        contentType: existing.httpMetadata?.contentType || contentType,
        size: existing.size,
      });
    }
    await reader.cancel();
    return privateMediaResponse(409, {error: 'media_upload_conflict'});
  }
  try {
    if (!await changePrivateMediaUsage(env, fetcher, {
      storedBytes: declaredBytes,
      classA: 1,
    })) {
      await reader.cancel();
      return privateMediaResponse(429, {error: 'free_tier_usage_limit_reached'});
    }
  } catch (error) {
    await reader.cancel();
    console.error('Private media quota reservation failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_quota_unavailable'});
  }
  let storedBytesReserved = true;
  try {
    const stored = await bucket.put(
      key,
      limitedMediaStream(prefix, remainder, reader, limit, declaredBytes),
      {
        onlyIf: {etagDoesNotMatch: '*'},
        httpMetadata: {
          contentType,
          cacheControl: 'private, no-store, max-age=0',
        },
        customMetadata,
      },
    );
    if (!stored) {
      if (!await changePrivateMediaUsage(env, fetcher, {classB: 1})) {
        storedBytesReserved = false;
        return privateMediaResponse(429, {error: 'free_tier_usage_limit_reached'});
      }
      const raced = await bucket.head(key);
      const old = raced?.customMetadata || {};
      if (
        raced &&
        old.ownerUid === identity.uid &&
        old.purpose === purpose &&
        old.coupleId === authorized.coupleId &&
        old.uploadId === uploadId
      ) {
        await changePrivateMediaUsage(env, fetcher, {
          storedBytes: -declaredBytes,
        });
        storedBytesReserved = false;
        return privateMediaResponse(200, {
          assetId: objectId,
          contentType,
          size: raced.size,
        });
      }
      await changePrivateMediaUsage(env, fetcher, {
        storedBytes: -declaredBytes,
      });
      storedBytesReserved = false;
      return privateMediaResponse(409, {error: 'media_upload_conflict'});
    }
    storedBytesReserved = false;
    return privateMediaResponse(201, {
      assetId: objectId,
      contentType,
      size: stored.size,
    });
  } catch (error) {
    let partial;
    let partialLookupSucceeded = false;
    try {
      if (!await changePrivateMediaUsage(env, fetcher, {classB: 1})) {
        storedBytesReserved = false;
        return privateMediaResponse(503, {error: 'private_media_quota_unavailable'});
      }
      partial = await bucket.head(key);
      partialLookupSucceeded = true;
    } catch (cleanupError) {
      console.error('Private media failure state lookup failed:', cleanupError.message);
    }
    if (partial) {
      const partialMetadata = partial.customMetadata || {};
      if (
        partialMetadata.ownerUid === identity.uid &&
        partialMetadata.purpose === purpose &&
        partialMetadata.coupleId === authorized.coupleId &&
        partialMetadata.mediaType === mediaType &&
        partialMetadata.uploadId === uploadId &&
        partial.size === declaredBytes &&
        partial.httpMetadata?.contentType === contentType
      ) {
        storedBytesReserved = false;
        return privateMediaResponse(201, {
          assetId: objectId,
          contentType,
          size: partial.size,
        });
      }
      console.error('Private media upload may have left an unverified object.');
      storedBytesReserved = false;
    } else if (partialLookupSucceeded && storedBytesReserved) {
      try {
        await changePrivateMediaUsage(env, fetcher, {
          storedBytes: -declaredBytes,
        });
      } catch (cleanupError) {
        console.error('Private media quota reservation cleanup failed:', cleanupError.message);
      }
    } else {
      storedBytesReserved = false;
    }
    if (error.message === 'media_file_too_large') {
      return privateMediaResponse(413, {error: 'media_file_too_large'});
    }
    if (error.message === 'media_size_mismatch') {
      return privateMediaResponse(400, {error: 'media_size_mismatch'});
    }
    console.error('Private media upload failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_unavailable'});
  }
}

async function downloadPrivateMedia(request, assetId, env, fetcher) {
  const authenticated = await authenticateMediaRequest(request, env, fetcher);
  if (authenticated.error) return authenticated.error;
  const {identity} = authenticated;
  const rateLimited = await mediaRateLimit(
    env.MEDIA_DOWNLOAD_LIMITER,
    identity.uid,
    'download_rate_limited',
  );
  if (rateLimited) return rateLimited;
  if (!/^[a-f0-9]{64}$/.test(assetId)) {
    return privateMediaResponse(404, {error: 'media_not_found'});
  }
  const bucket = env.MEDIA_BUCKET;
  if (!bucket || typeof bucket.get !== 'function') {
    return privateMediaResponse(503, {error: 'private_media_not_configured'});
  }
  try {
    if (!await changePrivateMediaUsage(env, fetcher, {classB: 1})) {
      return privateMediaResponse(429, {error: 'free_tier_usage_limit_reached'});
    }
  } catch (error) {
    console.error('Private media download quota check failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_quota_unavailable'});
  }
  let object;
  try {
    object = await bucket.get(
      `private/${assetId}`,
      request.headers.has('range') ? {range: request.headers} : undefined,
    );
  } catch (error) {
    console.error('Private media lookup failed:', error.message);
    return privateMediaResponse(503, {error: 'private_media_unavailable'});
  }
  if (!object) return privateMediaResponse(404, {error: 'media_not_found'});
  const metadata = object.customMetadata || {};
  if (
    !metadata.ownerUid ||
    !PRIVATE_MEDIA_PURPOSES.has(metadata.purpose) ||
    !PRIVATE_MEDIA_LIMITS[metadata.mediaType] ||
    !validPrivateMediaType(
      object.httpMetadata?.contentType || '',
      metadata.mediaType,
    ) ||
    object.size > PRIVATE_MEDIA_LIMITS[metadata.mediaType]
  ) {
    return privateMediaResponse(404, {error: 'media_not_found'});
  }
  try {
    const accessToken = await serviceAccountToken(env, fetcher);
    const owner = await getDocument(
      fetcher,
      env.FIREBASE_PROJECT_ID,
      `users/${metadata.ownerUid}`,
      accessToken,
    );
    if (!owner) return privateMediaResponse(404, {error: 'media_not_found'});
    if (metadata.purpose === 'profile') {
      if (identity.uid !== metadata.ownerUid) {
        const sharedCoupleId = metadata.coupleId;
        if (
          !sharedCoupleId ||
          owner.data.coupleId !== sharedCoupleId ||
          !await activeCoupleForUser(
            identity.uid,
            sharedCoupleId,
            env.FIREBASE_PROJECT_ID,
            env,
            fetcher,
          )
        ) {
          return privateMediaResponse(403, {error: 'media_access_denied'});
        }
      }
    } else if (
      !metadata.coupleId ||
      owner.data.coupleId !== metadata.coupleId ||
      !await activeCoupleForUser(
        identity.uid,
        metadata.coupleId,
        env.FIREBASE_PROJECT_ID,
        env,
        fetcher,
      )
    ) {
      return privateMediaResponse(403, {error: 'media_access_denied'});
    }
  } catch (error) {
    console.error('Private media access check failed:', error.message);
    return privateMediaResponse(503, {error: 'media_authorization_unavailable'});
  }
  if (!object.body) return privateMediaResponse(404, {error: 'media_not_found'});
  const headers = new Headers({
    'cache-control': 'private, no-store, max-age=0',
    pragma: 'no-cache',
    vary: 'Authorization',
    'x-content-type-options': 'nosniff',
    'content-type': object.httpMetadata.contentType,
    'accept-ranges': 'bytes',
  });
  if (object.range) {
    const {offset, length} = object.range;
    headers.set('content-length', String(length));
    headers.set(
      'content-range',
      `bytes ${offset}-${offset + length - 1}/${object.size}`,
    );
    return new Response(object.body, {status: 206, headers});
  }
  headers.set('content-length', String(object.size));
  return new Response(object.body, {status: 200, headers});
}

async function cloudinarySignature(params, secret) {
  const canonical = Object.keys(params)
    .sort()
    .map((key) => `${key}=${params[key]}`)
    .join('&');
  const digest = await crypto.subtle.digest(
    'SHA-1',
    new TextEncoder().encode(`${canonical}${secret}`),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}

function validMediaIntent(input) {
  return input &&
    typeof input === 'object' &&
    !Array.isArray(input) &&
    Object.keys(input).every((key) =>
      ['purpose', 'coupleId', 'mediaType', 'uploadId'].includes(key)) &&
    MEDIA_PURPOSES.has(input.purpose) &&
    typeof input.coupleId === 'string' &&
    (input.purpose === 'profile'
      ? input.coupleId === ''
      : /^[A-Za-z0-9_-]{1,128}$/.test(input.coupleId)) &&
    Object.hasOwn(MEDIA_RULES, input.mediaType) &&
    !(input.purpose === 'profile' && input.mediaType !== 'image') &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(input.uploadId || '');
}

async function signMedia(input, env, fetcher, identity) {
  const rateLimit = env.MEDIA_UPLOAD_LIMITER;
  if (!rateLimit || typeof rateLimit.limit !== 'function') {
    return response(503, {error: 'media_signing_not_configured'});
  }
  try {
    const result = await rateLimit.limit({key: identity.uid});
    if (!result.success) return response(429, {error: 'upload_rate_limited'});
  } catch {
    return response(503, {error: 'media_signing_unavailable'});
  }
  if (!validMediaIntent(input)) return response(400, {error: 'invalid_media_intent'});
  const {purpose, coupleId, mediaType, uploadId} = input;
  const coupleUpload = purpose !== 'profile';
  const projectId = env.FIREBASE_PROJECT_ID;
  const userPath = `users/${identity.uid}`;
  try {
    const accessToken = await serviceAccountToken(env, fetcher);
    const user = await getDocument(fetcher, projectId, userPath, accessToken);
    if (!user) return response(403, {error: 'media_owner_not_found'});
    if (coupleUpload) {
      const couple = await getDocument(
        fetcher,
        projectId,
        `couples/${coupleId}`,
        accessToken,
      );
      const members = couple?.data.memberIds;
      if (
        !couple ||
        !Array.isArray(members) ||
        members.length !== 2 ||
        !members.includes(identity.uid) ||
        user.data.coupleId !== coupleId
      ) {
        return response(403, {error: 'not_a_couple_member'});
      }
      const partnerUid = members.find((uid) => uid !== identity.uid);
      const partner = await getDocument(
        fetcher,
        projectId,
        `users/${partnerUid}`,
        accessToken,
      );
      if (!partner || partner.data.coupleId !== coupleId) {
        return response(403, {error: 'not_a_couple_member'});
      }
    }

    const cloudName = env.CLOUDINARY_CLOUD_NAME;
    const apiKey = env.CLOUDINARY_API_KEY;
    const apiSecret = env.CLOUDINARY_API_SECRET;
    if (!cloudName || !apiKey || !apiSecret) {
      return response(503, {error: 'media_upload_not_configured'});
    }
    const ownerHash = await sha256Hex(identity.uid);
    const {preset, resourceType} = MEDIA_RULES[mediaType];
    const publicId =
      `ourly/${purpose}/${coupleUpload ? coupleId : 'accounts'}/${ownerHash.slice(0, 20)}/${uploadId}`;
    const params = {
      overwrite: 'true',
      public_id: publicId,
      timestamp: String(Math.floor(Date.now() / 1000)),
      upload_preset: preset,
    };
    const signature = await cloudinarySignature(params, apiSecret);
    return response(200, {
      cloudName,
      apiKey,
      resourceType,
      uploadPreset: preset,
      timestamp: params.timestamp,
      signature,
      publicId,
      overwrite: true,
      allowedFormats: MEDIA_RULES[mediaType].allowedFormats,
      maxFileSize: MEDIA_RULES[mediaType].maxFileSize,
    });
  } catch (error) {
    console.error('Ourly media signing failed:', error.stack || error.message);
    return response(503, {error: 'media_signing_unavailable'});
  }
}

async function commitWrite(fetcher, projectId, accessToken, write) {
  const result = await fetcher(
    `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents:commit`,
    {
      method: 'POST',
      headers: {
        authorization: `Bearer ${accessToken}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({writes: [write]}),
    },
  );
  if (result.status === 409 || result.status === 412) return false;
  if (result.status === 400) {
    const failure = await result.clone().json().catch(() => ({}));
    if (
      failure.error?.status === 'FAILED_PRECONDITION' ||
      failure.error?.status === 'ABORTED'
    ) {
      return false;
    }
  }
  if (!result.ok) throw new Error('firestore_write_failed');
  return true;
}

async function commitWrites(fetcher, projectId, accessToken, writes) {
  const result = await fetcher(
    `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents:commit`,
    {
      method: 'POST',
      headers: {
        authorization: ['Bearer', accessToken].join(' '),
        'content-type': 'application/json',
      },
      body: JSON.stringify({writes}),
    },
  );
  if (result.status === 409 || result.status === 412) return false;
  if (result.status === 400) {
    const failure = await result.clone().json().catch(() => ({}));
    if (
      failure.error?.status === 'FAILED_PRECONDITION' ||
      failure.error?.status === 'ABORTED'
    ) {
      return false;
    }
  }
  if (!result.ok) throw new Error('firestore_write_failed');
  return true;
}

function firestoreDocumentName(projectId, path) {
  return `projects/${encodeURIComponent(projectId)}/databases/(default)/documents/${path
    .split('/')
    .map(encodeURIComponent)
    .join('/')}`;
}

function encodeBase64(bytes) {
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 0x8000));
  }
  return btoa(binary);
}

async function readBoundedMedia(request, maxBytes, declaredBytes) {
  const reader = request.body?.getReader();
  if (!reader) throw new Error('media_body_missing');
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const {done, value} = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes || total > declaredBytes) {
        await reader.cancel();
        throw new Error('media_file_too_large');
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  if (total !== declaredBytes || total === 0) {
    throw new Error('media_size_mismatch');
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes;
}

async function sha256BytesHex(bytes) {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}

function firestoreImageType(contentType) {
  return contentType === 'image/jpeg' ||
    contentType === 'image/png' ||
    contentType === 'image/webp';
}

function validFirestoreImageSignature(bytes, contentType) {
  if (contentType === 'image/jpeg') {
    return validJpegContainer(bytes);
  }
  if (contentType === 'image/png') {
    return validPngContainer(bytes);
  }
  if (contentType === 'image/webp') {
    return validWebpContainer(bytes);
  }
  return false;
}

function readUint32BE(bytes, offset) {
  return bytes[offset] * 0x1000000 +
    (bytes[offset + 1] << 16) +
    (bytes[offset + 2] << 8) +
    bytes[offset + 3];
}

function readUint32LE(bytes, offset) {
  return bytes[offset] +
    (bytes[offset + 1] << 8) +
    (bytes[offset + 2] << 16) +
    bytes[offset + 3] * 0x1000000;
}

function validPngContainer(bytes) {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (
    bytes.length < 45 ||
    !signature.every((byte, index) => bytes[index] === byte)
  ) {
    return false;
  }
  let offset = 8;
  let sawHeader = false;
  let sawData = false;
  while (offset + 12 <= bytes.length) {
    const length = readUint32BE(bytes, offset);
    const chunkEnd = offset + 12 + length;
    if (chunkEnd > bytes.length) return false;
    const type = String.fromCharCode(...bytes.subarray(offset + 4, offset + 8));
    if (!sawHeader) {
      if (type !== 'IHDR' || length !== 13) return false;
      const width = readUint32BE(bytes, offset + 8);
      const height = readUint32BE(bytes, offset + 12);
      const bitDepth = bytes[offset + 16];
      const colorType = bytes[offset + 17];
      const allowedDepths = {
        0: [1, 2, 4, 8, 16],
        2: [8, 16],
        3: [1, 2, 4, 8],
        4: [8, 16],
        6: [8, 16],
      };
      if (
        !width || !height || width * height > 12_000_000 ||
        !allowedDepths[colorType]?.includes(bitDepth) ||
        bytes[offset + 18] !== 0 ||
        bytes[offset + 19] !== 0 ||
        bytes[offset + 20] > 1
      ) {
        return false;
      }
      sawHeader = true;
    } else if (type === 'IHDR') {
      return false;
    }
    if (type === 'IDAT' && length > 0) sawData = true;
    if (type === 'IEND') {
      return length === 0 && sawData && chunkEnd === bytes.length;
    }
    offset = chunkEnd;
  }
  return false;
}

function validJpegContainer(bytes) {
  if (
    bytes.length < 16 ||
    bytes[0] !== 0xff ||
    bytes[1] !== 0xd8 ||
    bytes[bytes.length - 2] !== 0xff ||
    bytes[bytes.length - 1] !== 0xd9
  ) {
    return false;
  }
  const frameMarkers = new Set([
    0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7,
    0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf,
  ]);
  let offset = 2;
  let sawFrame = false;
  let sawScan = false;
  while (offset < bytes.length - 2) {
    if (bytes[offset] !== 0xff) return false;
    while (bytes[offset] === 0xff) offset++;
    const marker = bytes[offset++];
    if (marker === 0xd9) break;
    if (marker === 0xd8 || marker === 0x01 ||
        (marker >= 0xd0 && marker <= 0xd7)) {
      continue;
    }
    if (offset + 2 > bytes.length) return false;
    const segmentLength = (bytes[offset] << 8) | bytes[offset + 1];
    if (segmentLength < 2 || offset + segmentLength > bytes.length) return false;
    if (frameMarkers.has(marker)) {
      if (segmentLength < 8) return false;
      const height = (bytes[offset + 3] << 8) | bytes[offset + 4];
      const width = (bytes[offset + 5] << 8) | bytes[offset + 6];
      const components = bytes[offset + 7];
      if (
        !width || !height || width * height > 12_000_000 ||
        components < 1 || components > 4 ||
        segmentLength < 8 + components * 3
      ) {
        return false;
      }
      sawFrame = true;
    }
    offset += segmentLength;
    if (marker === 0xda) {
      sawScan = true;
      break;
    }
  }
  return sawFrame && sawScan;
}

function validWebpContainer(bytes) {
  if (
    bytes.length < 20 ||
    String.fromCharCode(...bytes.subarray(0, 4)) !== 'RIFF' ||
    readUint32LE(bytes, 4) !== bytes.length - 8 ||
    String.fromCharCode(...bytes.subarray(8, 12)) !== 'WEBP'
  ) {
    return false;
  }
  let offset = 12;
  let sawImageChunk = false;
  while (offset + 8 <= bytes.length) {
    const type = String.fromCharCode(...bytes.subarray(offset, offset + 4));
    const length = readUint32LE(bytes, offset + 4);
    const end = offset + 8 + length + (length % 2);
    if (end > bytes.length) return false;
    if (
      (type === 'VP8 ' && length >= 10) ||
      (type === 'VP8L' && length >= 5) ||
      (type === 'VP8X' && length >= 10)
    ) {
      sawImageChunk = true;
    }
    offset = end;
  }
  return sawImageChunk && offset === bytes.length;
}

function firestoreMediaPath(coupleId, assetId) {
  return `couples/${coupleId}/mediaPocAssets/${assetId}`;
}

function firestoreQuotaPath(uid) {
  return `_workerState/privateMediaQuota/${uid}`;
}

function firestoreWrite(projectId, path, fields, currentDocument) {
  return {
    update: {
      name: firestoreDocumentName(projectId, path),
      fields: firestoreEncodeFields(fields),
    },
    currentDocument,
  };
}

function firestoreDelete(projectId, path, currentDocument) {
  return {
    delete: firestoreDocumentName(projectId, path),
    currentDocument,
  };
}

function matchesExistingPrivateImage(document, {
  uid,
  coupleId,
  memberIds,
  purpose,
  uploadId,
  checksum,
  byteCount,
}) {
  return document.data.ownerUid === uid &&
    document.data.coupleId === coupleId &&
  Array.isArray(document.data.memberIds) &&
  document.data.memberIds.length === memberIds.length &&
  document.data.memberIds.every((memberId, index) => memberId === memberIds[index]) &&
  document.data.purpose === purpose &&
    document.data.uploadId === uploadId &&
    document.data.sha256 === checksum &&
    document.data.byteCount === byteCount &&
    document.data.verified === true;
}

async function firestorePrivateMediaUpload(request, env, fetcher) {
  const authenticated = await authenticateMediaRequest(request, env, fetcher);
  if (authenticated.error) return authenticated.error;
  const {identity} = authenticated;
  const rateLimited = await mediaRateLimit(
    env.MEDIA_UPLOAD_LIMITER,
    identity.uid,
    'upload_rate_limited',
  );
  if (rateLimited) return rateLimited;

  const purpose = request.headers.get('x-media-purpose') || '';
  const coupleId = request.headers.get('x-media-couple-id') || '';
  const uploadId = request.headers.get('x-media-upload-id') || '';
  const contentType = (request.headers.get('content-type') || '')
    .toLowerCase()
    .split(';')[0]
    .trim();
  const declaredBytes = Number(request.headers.get('content-length'));
  const expectedChecksum = request.headers.get('x-media-sha256') || '';
  if (
    Number.isSafeInteger(declaredBytes) &&
    declaredBytes > FIRESTORE_MEDIA_MAX_BYTES
  ) {
    return privateMediaResponse(413, {error: 'media_file_too_large'});
  }
  if (
    !FIRESTORE_PRIVATE_MEDIA_PURPOSES.has(purpose) ||
    !/^[A-Za-z0-9_-]{1,128}$/.test(coupleId) ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(uploadId) ||
    !firestoreImageType(contentType) ||
    !Number.isSafeInteger(declaredBytes) ||
    declaredBytes < 1 ||
    declaredBytes > FIRESTORE_MEDIA_MAX_BYTES ||
    !/^[0-9a-f]{64}$/.test(expectedChecksum) ||
    request.headers.has('content-encoding') ||
    !request.body
  ) {
    return privateMediaResponse(400, {error: 'invalid_media_request'});
  }

  let imageBytes;
  try {
    imageBytes = await readBoundedMedia(
      request,
      FIRESTORE_MEDIA_MAX_BYTES,
      declaredBytes,
    );
  } catch (error) {
    if (error.message === 'media_file_too_large') {
      return privateMediaResponse(413, {error: 'media_file_too_large'});
    }
    return privateMediaResponse(400, {error: 'invalid_media_body'});
  }
  if (!validFirestoreImageSignature(imageBytes, contentType)) {
    return privateMediaResponse(415, {error: 'media_signature_mismatch'});
  }
  let actualChecksum;
  try {
    actualChecksum = await sha256BytesHex(imageBytes);
  } catch (error) {
    console.error('Private Firestore media checksum failed:', error.message);
    return privateMediaResponse(503, {error: 'media_verification_unavailable'});
  }
  if (actualChecksum !== expectedChecksum) {
    return privateMediaResponse(422, {error: 'media_checksum_mismatch'});
  }

  let authorized;
  let accessToken;
  try {
    authorized = await authorizeMediaIntent(
      identity,
      purpose,
      coupleId,
      env.FIREBASE_PROJECT_ID,
      env,
      fetcher,
    );
    if (!authorized) {
      return privateMediaResponse(403, {error: 'media_access_denied'});
    }
    accessToken = await serviceAccountToken(env, fetcher);
  } catch (error) {
    console.error('Private Firestore media authorization failed:', error.message);
    return privateMediaResponse(503, {error: 'media_authorization_unavailable'});
  }

  const assetId = (await sha256Hex(
    `${identity.uid}:${coupleId}:${purpose}:${uploadId}`,
  )).slice(0, 32);
  const assetPath = firestoreMediaPath(coupleId, assetId);
  const chunkCount = Math.ceil(imageBytes.byteLength / FIRESTORE_MEDIA_CHUNK_BYTES);
  const chunks = Array.from({length: chunkCount}, (_, index) =>
    imageBytes.subarray(
      index * FIRESTORE_MEDIA_CHUNK_BYTES,
      Math.min((index + 1) * FIRESTORE_MEDIA_CHUNK_BYTES, imageBytes.byteLength),
    ));
  const quotaPath = firestoreQuotaPath(identity.uid);
  const now = new Date();
  const day = now.toISOString().slice(0, 10);

  for (let attempt = 0; attempt < 4; attempt++) {
    let existing;
    let quota;
    try {
      existing = await getDocument(
        fetcher,
        env.FIREBASE_PROJECT_ID,
        assetPath,
        accessToken,
      );
      if (existing) {
        if (matchesExistingPrivateImage(existing, {
          uid: identity.uid,
          coupleId,
          memberIds: authorized.memberIds,
          purpose,
          uploadId,
          checksum: actualChecksum,
          byteCount: imageBytes.byteLength,
        })) {
          return privateMediaResponse(200, {
            assetId,
            byteCount: imageBytes.byteLength,
            chunkCount,
            mimeType: contentType,
            sha256: actualChecksum,
          });
        }
        return privateMediaResponse(409, {error: 'media_upload_conflict'});
      }
      quota = await getDocument(
        fetcher,
        env.FIREBASE_PROJECT_ID,
        quotaPath,
        accessToken,
      );
    } catch (error) {
      console.error('Private Firestore media preflight failed:', error.message);
      return privateMediaResponse(503, {error: 'media_storage_unavailable'});
    }

    const previousQuota = quota?.data || {};
    const storedBytes = Number(previousQuota.storedBytes || 0);
    const dailyBytes = previousQuota.day === day
      ? Number(previousQuota.dailyBytes || 0)
      : 0;
    const dailyUploads = previousQuota.day === day
      ? Number(previousQuota.dailyUploads || 0)
      : 0;
    if (
      !Number.isSafeInteger(storedBytes) ||
      !Number.isSafeInteger(dailyBytes) ||
      !Number.isSafeInteger(dailyUploads) ||
      storedBytes < 0 ||
      dailyBytes < 0 ||
      dailyUploads < 0
    ) {
      console.error('Private Firestore media quota data is invalid.');
      return privateMediaResponse(503, {error: 'media_quota_unavailable'});
    }
    if (
      storedBytes + imageBytes.byteLength > FIRESTORE_MEDIA_USER_STORAGE_BYTES ||
      dailyBytes + imageBytes.byteLength > FIRESTORE_MEDIA_USER_DAILY_BYTES ||
      dailyUploads >= 10
    ) {
      return privateMediaResponse(429, {error: 'media_quota_exceeded'});
    }

    const quotaFields = {
      storedBytes: storedBytes + imageBytes.byteLength,
      day,
      dailyBytes: dailyBytes + imageBytes.byteLength,
      dailyUploads: dailyUploads + 1,
    };
    const writes = chunks.map((chunk, index) => {
      const path = `${assetPath}/chunks/${index}`;
      return firestoreWrite(env.FIREBASE_PROJECT_ID, path, {
        ownerUid: identity.uid,
        index,
        chunkCount,
        byteCount: chunk.byteLength,
        payload: {bytesValue: encodeBase64(chunk)},
      }, {exists: false});
    });
    writes.push(firestoreWrite(env.FIREBASE_PROJECT_ID, assetPath, {
      ownerUid: identity.uid,
      coupleId,
      memberIds: authorized.memberIds,
      purpose,
      mimeType: contentType,
      byteCount: imageBytes.byteLength,
      chunkCount,
      chunkByteCounts: chunks.map((chunk) => chunk.byteLength),
      sha256: actualChecksum,
      uploadId,
      verified: true,
      schemaVersion: 1,
      createdAt: {__timestamp: now.toISOString()},
    }, {exists: false}));
    writes.push(firestoreWrite(
      env.FIREBASE_PROJECT_ID,
      quotaPath,
      quotaFields,
      quota
        ? {updateTime: quota.updateTime}
        : {exists: false},
    ));

    try {
      if (await commitWrites(
        fetcher,
        env.FIREBASE_PROJECT_ID,
        accessToken,
        writes,
      )) {
        return privateMediaResponse(201, {
          assetId,
          byteCount: imageBytes.byteLength,
          chunkCount,
          mimeType: contentType,
          sha256: actualChecksum,
        });
      }
    } catch (error) {
      console.error('Private Firestore media commit failed:', error.message);
      return privateMediaResponse(503, {error: 'media_storage_unavailable'});
    }
  }
  return privateMediaResponse(409, {error: 'media_upload_contention'});
}

async function firestorePrivateMediaDelete(request, env, fetcher) {
  const authenticated = await authenticateMediaRequest(request, env, fetcher);
  if (authenticated.error) return authenticated.error;
  const {identity} = authenticated;
  const rateLimited = await mediaRateLimit(
    env.MEDIA_UPLOAD_LIMITER,
    identity.uid,
    'media_delete_rate_limited',
  );
  if (rateLimited) return rateLimited;

  const contentLength = Number(request.headers.get('content-length'));
  if (
    (request.headers.get('content-type') || '').split(';')[0].trim().toLowerCase() !==
      'application/json' ||
    request.headers.has('content-encoding') ||
    !Number.isSafeInteger(contentLength) ||
    contentLength < 2 ||
    contentLength > 1024
  ) {
    return privateMediaResponse(400, {error: 'invalid_delete_request'});
  }
  let input;
  try {
    const body = await readBoundedMedia(request, 1024, contentLength);
    input = JSON.parse(new TextDecoder().decode(body));
  } catch {
    return privateMediaResponse(400, {error: 'invalid_delete_request'});
  }
  if (
    !input ||
    Object.keys(input).length !== 2 ||
    typeof input.coupleId !== 'string' ||
    !/^[A-Za-z0-9_-]{1,128}$/.test(input.coupleId) ||
    typeof input.assetId !== 'string' ||
    !/^[a-f0-9]{32}$/.test(input.assetId)
  ) {
    return privateMediaResponse(400, {error: 'invalid_delete_request'});
  }

  const assetPath = firestoreMediaPath(input.coupleId, input.assetId);
  const quotaPath = firestoreQuotaPath(identity.uid);
  let accessToken;
  try {
    accessToken = await serviceAccountToken(env, fetcher);
  } catch (error) {
    console.error('Private Firestore media delete auth failed:', error.message);
    return privateMediaResponse(503, {error: 'media_storage_unavailable'});
  }

  for (let attempt = 0; attempt < 4; attempt++) {
    let asset;
    let quota;
    let chunks = [];
    try {
      asset = await getDocument(fetcher, env.FIREBASE_PROJECT_ID, assetPath, accessToken);
      if (!asset) return privateMediaResponse(200, {deleted: true});
      if (
        asset.data.verified !== true ||
        asset.data.ownerUid !== identity.uid ||
        asset.data.coupleId !== input.coupleId ||
        !FIRESTORE_PRIVATE_MEDIA_PURPOSES.has(asset.data.purpose) ||
        !Number.isSafeInteger(asset.data.byteCount) ||
        asset.data.byteCount < 1 ||
        !Number.isSafeInteger(asset.data.chunkCount) ||
        asset.data.chunkCount < 1 ||
        asset.data.chunkCount > FIRESTORE_MEDIA_CHUNK_COUNT
      ) {
        return privateMediaResponse(403, {error: 'media_access_denied'});
      }
      const authorized = await authorizeMediaIntent(
        identity,
        asset.data.purpose,
        input.coupleId,
        env.FIREBASE_PROJECT_ID,
        env,
        fetcher,
      );
      if (
        !authorized ||
        !Array.isArray(asset.data.memberIds) ||
        asset.data.memberIds.length !== authorized.memberIds.length ||
        !asset.data.memberIds.every(
          (memberId, index) => memberId === authorized.memberIds[index],
        )
      ) {
        return privateMediaResponse(403, {error: 'media_access_denied'});
      }
      for (let index = 0; index < asset.data.chunkCount; index++) {
        const chunk = await getDocument(
          fetcher,
          env.FIREBASE_PROJECT_ID,
          `${assetPath}/chunks/${index}`,
          accessToken,
        );
        if (
          !chunk ||
          chunk.data.ownerUid !== identity.uid ||
          chunk.data.index !== index ||
          chunk.data.chunkCount !== asset.data.chunkCount
        ) {
          return privateMediaResponse(503, {error: 'media_cleanup_incomplete'});
        }
        chunks.push(chunk);
      }
      quota = await getDocument(
        fetcher,
        env.FIREBASE_PROJECT_ID,
        quotaPath,
        accessToken,
      );
    } catch (error) {
      console.error('Private Firestore media delete preflight failed:', error.message);
      return privateMediaResponse(503, {error: 'media_storage_unavailable'});
    }
    const storedBytes = Number(quota?.data.storedBytes);
    if (
      !quota ||
      !Number.isSafeInteger(storedBytes) ||
      storedBytes < asset.data.byteCount
    ) {
      return privateMediaResponse(503, {error: 'media_quota_unavailable'});
    }
    const writes = [
      ...chunks.map((chunk, index) => firestoreDelete(
        env.FIREBASE_PROJECT_ID,
        `${assetPath}/chunks/${index}`,
        {updateTime: chunk.updateTime},
      )),
      firestoreDelete(
        env.FIREBASE_PROJECT_ID,
        assetPath,
        {updateTime: asset.updateTime},
      ),
      firestoreWrite(
        env.FIREBASE_PROJECT_ID,
        quotaPath,
        {...quota.data, storedBytes: storedBytes - asset.data.byteCount},
        {updateTime: quota.updateTime},
      ),
    ];
    try {
      if (await commitWrites(
        fetcher,
        env.FIREBASE_PROJECT_ID,
        accessToken,
        writes,
      )) {
        return privateMediaResponse(200, {deleted: true});
      }
    } catch (error) {
      console.error('Private Firestore media delete commit failed:', error.message);
      return privateMediaResponse(503, {error: 'media_storage_unavailable'});
    }
  }
  return privateMediaResponse(409, {error: 'media_delete_contention'});
}

function notificationFor(kind, data, preferences) {
  const category = kind === 'plans' && data.category === 'Class'
    ? 'Class Reminders'
    : CATEGORIES[kind];
  if (preferences[category] === false) return null;
  if (kind === 'messages') {
    const body = preferences['Message Previews'] === false
      ? 'Open Ourly to read your partner’s message.'
      : String(
        data.text ||
          ({image: 'Photo', video: 'Video', audio: 'Voice note'}[data.type]) ||
          'New message',
      ).slice(0, 160);
    return {category, title: 'Your love sent a message 💕', body};
  }
  const title = {
    plans: 'A new plan together 💗',
    notes: 'A note for you 💌',
    memories: 'A new memory together 💕',
  }[kind];
  return {
    category,
    title,
    body: String(data.title || 'Open Ourly to see what’s new.').slice(0, 160),
  };
}

async function claimNotification(
  fetcher,
  projectId,
  accessToken,
  path,
  fields,
) {
  const existing = await getDocument(fetcher, projectId, path, accessToken);
  const now = Date.now();
  if (!existing) {
    const created = await commitWrite(fetcher, projectId, accessToken, {
      update: {
        name: documentUrl(projectId, path)
          .replace('https://firestore.googleapis.com/v1/', ''),
        fields: firestoreEncodeFields({
          ...fields,
          deliveryState: 'sending',
          deliveryLeaseUntil: firestoreTimestamp(new Date(now + LEASE_MS)),
        }),
      },
      currentDocument: {exists: false},
    });
    return created ? 'claimed' : 'busy';
  }
  const state = existing.data.deliveryState;
  if (state === 'sent' || state === 'skipped') return 'done';
  const leaseMillis = Date.parse(existing.data.deliveryLeaseUntil || '');
  if (Number.isFinite(leaseMillis) && leaseMillis > now) return 'busy';
  const updated = await commitWrite(fetcher, projectId, accessToken, {
    update: {
      name: existing.name,
      fields: firestoreEncodeFields({
        deliveryState: 'sending',
        deliveryLeaseUntil: firestoreTimestamp(new Date(now + LEASE_MS)),
      }),
    },
    updateMask: {fieldPaths: ['deliveryState', 'deliveryLeaseUntil']},
    currentDocument: {updateTime: existing.updateTime},
  });
  return updated ? 'claimed' : 'busy';
}

async function updateNotificationState(
  fetcher,
  projectId,
  accessToken,
  path,
  state,
  delivered = false,
) {
  for (let attempt = 0; attempt < 3; attempt++) {
    const existing = await getDocument(fetcher, projectId, path, accessToken);
    if (!existing) throw new Error('notification_record_missing');
    const fields = {
      deliveryState: state,
      deliveryLeaseUntil: null,
      ...(delivered ? {deliveredAt: firestoreTimestamp(new Date())} : {}),
    };
    const updated = await commitWrite(fetcher, projectId, accessToken, {
      update: {
        name: existing.name,
        fields: firestoreEncodeFields(fields),
      },
      updateMask: {fieldPaths: Object.keys(fields)},
      currentDocument: {updateTime: existing.updateTime},
    });
    if (updated) return;
  }
  throw new Error('notification_record_update_conflict');
}

async function removeInvalidTokens(
  fetcher,
  projectId,
  accessToken,
  userPath,
  invalidTokens,
) {
  for (let attempt = 0; attempt < 3; attempt++) {
    const user = await getDocument(fetcher, projectId, userPath, accessToken);
    if (!user) return;
    const tokens = Array.isArray(user.data.fcmTokens) ? user.data.fcmTokens : [];
    const next = tokens.filter((token) => !invalidTokens.has(token));
    if (next.length === tokens.length) return;
    const updated = await commitWrite(fetcher, projectId, accessToken, {
      update: {
        name: user.name,
        fields: firestoreEncodeFields({fcmTokens: next}),
      },
      updateMask: {fieldPaths: ['fcmTokens']},
      currentDocument: {updateTime: user.updateTime},
    });
    if (updated) return;
  }
}

function safeEventRequest(value) {
  return value &&
    typeof value === 'object' &&
    Object.keys(value).every((key) => ['coupleId', 'kind', 'documentId'].includes(key)) &&
    typeof value.coupleId === 'string' &&
    /^[A-Za-z0-9_-]{1,128}$/.test(value.coupleId) &&
    KIND_SET.has(value.kind) &&
    typeof value.documentId === 'string' &&
    /^[A-Za-z0-9_-]{1,128}$/.test(value.documentId);
}

function fcmPayload({
  recipientUid,
  senderUid,
  coupleId,
  kind,
  eventId,
  notificationId,
  payload,
}) {
  const body = {
    message: {
      notification: {title: payload.title, body: payload.body},
      data: {
        title: payload.title,
        body: payload.body,
        type: kind,
        category: payload.category,
        recipientUid,
        senderUid,
        coupleId,
        eventId,
        notificationId,
      },
      android: {
        priority: 'HIGH',
        notification: {
          channel_id: 'ourly_partner',
          tag: notificationId,
          icon: 'ic_notification',
        },
      },
    },
  };
  return {
    message: body.message,
  };
}

async function deliver(request, env, fetcher) {
  const projectId = env.FIREBASE_PROJECT_ID;
  const authorization = request.headers.get('authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(authorization);
  if (!match) return response(401, {error: 'unauthenticated'});
  let identity;
  try {
    identity = await verifyFirebaseIdToken(match[1], projectId, fetcher);
  } catch {
    return response(401, {error: 'invalid_authentication'});
  }

  let input;
  try {
    if (!request.headers.get('content-type')?.includes('application/json')) {
      return response(400, {error: 'invalid_request'});
    }
    const text = await readRequestBody(request, 2048);
    if (text === null) return response(413, {error: 'request_too_large'});
    input = JSON.parse(text);
  } catch {
    return response(400, {error: 'invalid_request'});
  }
  if (!safeEventRequest(input)) return response(400, {error: 'invalid_event'});

  try {
    const accessToken = await serviceAccountToken(env, fetcher);
    const {coupleId, kind, documentId} = input;
    const couplePath = `couples/${coupleId}`;
    const userPath = `users/${identity.uid}`;
    const eventPath = `${couplePath}/${kind}/${documentId}`;
    const [couple, sender, event] = await Promise.all([
      getDocument(fetcher, projectId, couplePath, accessToken),
      getDocument(fetcher, projectId, userPath, accessToken),
      getDocument(fetcher, projectId, eventPath, accessToken),
    ]);
    const members = couple?.data.memberIds;
    if (
      !couple ||
      !sender ||
      !Array.isArray(members) ||
      members.length !== 2 ||
      !members.includes(identity.uid) ||
      sender.data.coupleId !== coupleId
    ) {
      return response(403, {error: 'not_a_couple_member'});
    }
    if (!event) return response(404, {error: 'event_not_found'});
    const data = event.data;
    const author = kind === 'messages' ? data.senderId : data.authorId;
    if (author !== identity.uid) return response(403, {error: 'not_event_author'});
    const created = Date.parse(data.createdAt || '');
    if (
      !Number.isFinite(created) ||
      created > Date.now() + 60_000 ||
      Date.now() - created > EVENT_MAX_AGE_MS
    ) {
      return response(403, {error: 'event_outside_delivery_window'});
    }
    const partnerUid = members.find((uid) => uid !== identity.uid);
    if (!partnerUid) return response(403, {error: 'recipient_not_found'});
    const recipientPath = `users/${partnerUid}`;
    const recipient = await getDocument(fetcher, projectId, recipientPath, accessToken);
    if (!recipient || recipient.data.coupleId !== coupleId) {
      return response(403, {error: 'recipient_not_a_couple_member'});
    }
    const notification = notificationFor(
      kind,
      data,
      recipient.data.notificationPreferences || {},
    );
    if (!notification) return response(200, {status: 'preference_disabled'});

    const profile = await getDocument(
      fetcher,
      projectId,
      `${couplePath}/profiles/${identity.uid}`,
      accessToken,
    );
    if (kind === 'messages' && typeof profile?.data.name === 'string') {
      notification.title = profile.data.name.slice(0, 60);
    }
    const eventId = `${couplePath}/${kind}/${documentId}`;
    const notificationId = await sha256Hex(eventId);
    const notificationPath = `${recipientPath}/notifications/${notificationId}`;
    const fields = {
      title: notification.title.slice(0, 120),
      body: notification.body.slice(0, 160),
      type: kind,
      category: String(data.category || ''),
      coupleId,
      eventId,
      createdAt: firestoreTimestamp(new Date()),
      readAt: null,
    };
    const claim = await claimNotification(
      fetcher,
      projectId,
      accessToken,
      notificationPath,
      fields,
    );
    if (claim === 'done') return response(200, {status: 'duplicate'});
    if (claim === 'busy') return response(202, {status: 'delivery_in_progress'});

    const tokens = [...new Set(
      (Array.isArray(recipient.data.fcmTokens) ? recipient.data.fcmTokens : [])
        .filter((token) => typeof token === 'string' && token.length > 0),
    )].slice(0, 20);
    if (tokens.length === 0) {
      await updateNotificationState(
        fetcher,
        projectId,
        accessToken,
        notificationPath,
        'skipped',
      );
      return response(200, {status: 'recorded_without_push_token'});
    }

    const invalidTokens = new Set();
    const outcomes = await Promise.all(tokens.map(async (token) => {
      const fcm = fcmPayload({
        recipientUid: partnerUid,
        senderUid: identity.uid,
        coupleId,
        kind,
        eventId,
        notificationId,
        payload: notification,
      }      );
      fcm.message.token = token;
      const result = await fetcher(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/messages:send`,
        {
          method: 'POST',
          headers: {
            authorization: `Bearer ${accessToken}`,
            'content-type': 'application/json',
          },
          body: JSON.stringify({message: fcm.message}),
        },
      );
      if (result.ok) return {token, sent: true, invalid: false};
      const failure = await result.json().catch(() => ({}));
      const error = failure.error || {};
      const message = `${error.status || ''} ${error.message || ''}`;
      const unregistered = (error.details || []).some(
        (detail) => detail.errorCode === 'UNREGISTERED',
      );
      return {
        token,
        sent: false,
        invalid: unregistered ||
          /registration token is not a valid|requested entity was not found/i.test(message),
      };
    }));
    const sent = outcomes.filter((outcome) => outcome.sent).length;
    const transientFailure = outcomes.some(
      (outcome) => !outcome.sent && !outcome.invalid,
    );
    for (const outcome of outcomes) {
      if (outcome.invalid) invalidTokens.add(outcome.token);
    }
    if (invalidTokens.size) {
      await removeInvalidTokens(
        fetcher,
        projectId,
        accessToken,
        recipientPath,
        invalidTokens,
      );
    }
    if (transientFailure && sent === 0) {
      await updateNotificationState(
        fetcher,
        projectId,
        accessToken,
        notificationPath,
        'failed',
      );
      return response(502, {error: 'push_delivery_failed'});
    }
    await updateNotificationState(
      fetcher,
      projectId,
      accessToken,
      notificationPath,
      sent > 0 ? 'sent' : 'skipped',
      sent > 0,
    );
    return response(200, {status: sent > 0 ? 'sent' : 'recorded_without_push_token'});
  } catch (error) {
    console.error('Ourly notification delivery failed:', error.stack || error.message);
    return response(503, {error: 'delivery_unavailable'});
  }
}

async function upload(request, env, fetcher) {
  const authorization = request.headers.get('authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(authorization);
  if (!match) return response(401, {error: 'unauthenticated'});
  let identity;
  try {
    identity = await verifyFirebaseIdToken(
      match[1],
      env.FIREBASE_PROJECT_ID,
      fetcher,
    );
  } catch {
    return response(401, {error: 'invalid_authentication'});
  }
  try {
    if (!request.headers.get('content-type')?.includes('application/json')) {
      return response(400, {error: 'invalid_request'});
    }
    const text = await readRequestBody(request, 4096);
    if (text === null) return response(413, {error: 'request_too_large'});
    let input;
    try {
      input = JSON.parse(text);
    } catch {
      return response(400, {error: 'invalid_request'});
    }
    return await signMedia(input, env, fetcher, identity);
  } catch (error) {
    console.error('Ourly media signing failed:', error.stack || error.message);
    return response(503, {error: 'media_signing_unavailable'});
  }
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const isPrivateMediaObject = /^\/media\/object\/[a-f0-9]{64}$/.test(
      url.pathname,
    );
    const isFirestoreMediaUpload =
      url.pathname === '/media/firestore/upload';
    const isFirestoreMediaDelete =
      url.pathname === '/media/firestore/delete';
    const isPreflightPath = url.pathname === '/deliver' ||
        url.pathname === '/media/sign' ||
        url.pathname === '/media/upload' ||
        isFirestoreMediaUpload ||
        isFirestoreMediaDelete ||
        isPrivateMediaObject;
    if (isPreflightPath && request.method === 'OPTIONS') {
      return preflight(request, env);
    }
    if (url.pathname === '/health' && request.method === 'GET') {
      return corsResponse(request, env, response(200, {status: 'ok'}));
    }
    if (
      url.pathname !== '/deliver' &&
      url.pathname !== '/media/sign' &&
      url.pathname !== '/media/upload' &&
      !isFirestoreMediaUpload &&
      !isFirestoreMediaDelete &&
      !isPrivateMediaObject
    ) {
      return corsResponse(request, env, response(404, {error: 'not_found'}));
    }
    if (
      (url.pathname === '/media/upload' || isPrivateMediaObject) &&
      env.PRIVATE_MEDIA_ENABLED !== 'true'
    ) {
      return corsResponse(request, env, response(404, {error: 'not_found'}));
    }
    if (
      (isFirestoreMediaUpload || isFirestoreMediaDelete) &&
      env.PRIVATE_FIRESTORE_MEDIA_ENABLED !== 'true'
    ) {
      return corsResponse(request, env, response(404, {error: 'not_found'}));
    }
    if (
      (isPrivateMediaObject && request.method !== 'GET') ||
      (!isPrivateMediaObject && request.method !== 'POST')
    ) {
      return corsResponse(request, env, response(405, {error: 'method_not_allowed'}));
    }
    if (request.headers.has('origin') && !allowedOrigin(request.headers.get('origin'), env)) {
      return corsResponse(request, env, response(403, {error: 'origin_not_allowed'}));
    }
    if (!env.FIREBASE_PROJECT_ID) {
      return corsResponse(request, env, response(503, {error: 'worker_not_configured'}));
    }
    const fetcher = env.FETCH || fetch;
    if (url.pathname === '/media/upload') {
      return corsResponse(
        request,
        env,
        await uploadPrivateMedia(request, env, fetcher),
      );
    }
    if (isFirestoreMediaUpload) {
      return corsResponse(
        request,
        env,
        await firestorePrivateMediaUpload(request, env, fetcher),
      );
    }
    if (isFirestoreMediaDelete) {
      return corsResponse(
        request,
        env,
        await firestorePrivateMediaDelete(request, env, fetcher),
      );
    }
    if (isPrivateMediaObject) {
      return corsResponse(
        request,
        env,
        await downloadPrivateMedia(
          request,
          url.pathname.split('/').pop(),
          env,
          fetcher,
        ),
      );
    }
    if (url.pathname === '/media/sign') {
      return corsResponse(request, env, await upload(request, env, fetcher));
    }
    return corsResponse(request, env, await deliver(request, env, fetcher));
  },
};
