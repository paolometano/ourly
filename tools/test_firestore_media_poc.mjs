import assert from 'node:assert/strict';
import {createHash, randomBytes} from 'node:crypto';
import {deflateSync} from 'node:zlib';

const host = process.env.FIRESTORE_EMULATOR_HOST;
assert(host && /^(127\.0\.0\.1|localhost):\d+$/.test(host),
  'Use a local Firestore emulator only.');

const project = 'demo-ourly-media-poc';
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
const timestamp = (value = new Date().toISOString()) => ({timestampValue: value});
const bytes = (value) => ({bytesValue: Buffer.from(value).toString('base64')});
const field = (value) => {
  if (typeof value === 'string') return string(value);
  if (Number.isInteger(value)) return integer(value);
  return value;
};
const fields = (value) => Object.fromEntries(
  Object.entries(value).map(([key, item]) => [key, field(item)]),
);

async function request(path, {uid, admin = false, method = 'GET', body} = {}) {
  const response = await fetch(`${root}/${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(uid || admin
        ? {Authorization: `Bearer ${admin ? 'owner' : token(uid)}`}
        : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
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

function set(path, value, transforms = []) {
  return {
    update: {name: name(path), fields: value},
    ...(transforms.length
      ? {updateTransforms: transforms.map((fieldPath) => ({
        fieldPath,
        setToServerValue: 'REQUEST_TIME',
      }))}
      : {}),
  };
}

function coupleSeed(cid, memberIds) {
  return [
    set(`couples/${cid}`, {
      memberIds: {arrayValue: {values: memberIds.map(string)}},
    }),
    ...memberIds.map((uid) => set(`users/${uid}`, {coupleId: string(cid)})),
  ];
}

const cid = 'media-poc-room';
const otherCid = 'other-media-room';
const assetId = '0123456789abcdef0123456789abcdef';

function crc32(content) {
  let crc = 0xffffffff;
  for (const byte of content) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
    }
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function pngChunk(type, content) {
  const typeBytes = Buffer.from(type);
  const chunk = Buffer.alloc(12 + content.length);
  chunk.writeUInt32BE(content.length, 0);
  typeBytes.copy(chunk, 4);
  content.copy(chunk, 8);
  chunk.writeUInt32BE(crc32(Buffer.concat([typeBytes, content])), 8 + content.length);
  return chunk;
}

function makePngFixture(width, height) {
  const rows = Buffer.alloc((width * 4 + 1) * height);
  for (let row = 0; row < height; row++) {
    const rowStart = row * (width * 4 + 1);
    rows[rowStart] = 0;
    randomBytes(width * 4).copy(rows, rowStart + 1);
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8;
  header[9] = 6;
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk('IHDR', header),
    pngChunk('IDAT', deflateSync(rows)),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

const imageFixture = makePngFixture(500, 500);

function imageChunks(content) {
  const chunkSize = 262144;
  const chunks = [];
  for (let offset = 0; offset < content.length; offset += chunkSize) {
    chunks.push(content.subarray(offset, offset + chunkSize));
  }
  return chunks;
}

function chunkWrite(cidValue, id, index, payload, chunkCount = 1) {
  return set(`couples/${cidValue}/mediaPocAssets/${id}/chunks/${index}`, {
    ownerUid: string('alice'),
    index: integer(index),
    chunkCount: integer(chunkCount),
    byteCount: integer(payload.length),
    payload: bytes(payload),
  });
}

function manifestWrite(cidValue, id, content, chunks, extra = {}) {
  const digest = createHash('sha256').update(content).digest('hex');
  return set(`couples/${cidValue}/mediaPocAssets/${id}`, {
    ownerUid: string('alice'),
    purpose: string('memory'),
    mimeType: string('image/png'),
    byteCount: integer(content.length),
    chunkCount: integer(chunks.length),
    chunkByteCounts: {arrayValue: {values: chunks.map((chunk) => integer(chunk.length))}},
    sha256: string(digest),
    createdAt: timestamp(),
    schemaVersion: integer(1),
    ...extra,
  }, ['createdAt']);
}

function deleteAssetWrites(cidValue, id, count) {
  return [
    {delete: name(`couples/${cidValue}/mediaPocAssets/${id}`)},
    ...Array.from({length: count}, (_, index) => ({
      delete: name(`couples/${cidValue}/mediaPocAssets/${id}/chunks/${index}`),
    })),
  ];
}

function assertMagicBytes(content, mimeType) {
  if (mimeType === 'image/jpeg') {
    assert(content.length >= 3 && content[0] === 0xff &&
      content[1] === 0xd8 && content[2] === 0xff, 'invalid JPEG signature');
    return;
  }
  if (mimeType === 'image/png') {
    assert(content.subarray(0, 8).equals(Buffer.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
    ])), 'invalid PNG signature');
    return;
  }
  if (mimeType === 'image/webp') {
    assert(content.subarray(0, 4).toString() === 'RIFF' &&
      content.subarray(8, 12).toString() === 'WEBP', 'invalid WebP signature');
    return;
  }
  assert.fail('unsupported compressed image format');
}

async function expectStatus(label, expected, path, options) {
  const result = await request(path, options);
  assert.equal(result.status, expected, `${label}: ${result.body}`);
  console.log(`PASS ${label}`);
}

async function expectCommit(label, expected, uid, writes, admin = false) {
  const result = await commit(uid, writes, admin);
  assert.equal(result.status, expected, `${label}: ${result.body}`);
  console.log(`PASS ${label}`);
}

const seeded = await commit(null, [
  ...coupleSeed(cid, ['alice', 'bob']),
  ...coupleSeed(otherCid, ['mallory', 'trent']),
], true);
assert.equal(seeded.status, 200, `Seed emulator records: ${seeded.body}`);

assertMagicBytes(imageFixture, 'image/png');
assert(imageFixture.length > 524288 && imageFixture.length <= 1048576);
const chunks = imageChunks(imageFixture);
assert.equal(chunks.length, 4);

await expectStatus('anonymous manifest denied', 403,
  `couples/${cid}/mediaPocAssets/${assetId}`);
await expectStatus('outsider manifest denied', 403,
  `couples/${cid}/mediaPocAssets/${assetId}`, {uid: 'mallory'});
await expectStatus('cross-couple manifest denied', 403,
  `couples/${otherCid}/mediaPocAssets/${assetId}`, {uid: 'alice'});
await expectStatus('opaque IDs cannot be enumerated', 403,
  `couples/${cid}/mediaPocAssets`, {uid: 'alice'});

assert.throws(() => assertMagicBytes(Buffer.from('not an image'), 'image/png'));
console.log('PASS client-side image signature validation rejects invalid PNG');
assert.throws(() => assertMagicBytes(imageFixture, 'video/mp4'));

const uploadStartedAt = performance.now();
await expectCommit('four bounded chunks upload at the 1 MiB prototype cap', 200, 'alice',
  chunks.map((chunk, index) =>
    chunkWrite(cid, assetId, index, chunk, chunks.length)));
console.log(`METRIC 1 MiB four-chunk upload: ${(performance.now() - uploadStartedAt).toFixed(1)} ms (emulator, local)`);
const pendingChunk = await request(
  `couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, {uid: 'alice'});
assert.equal(pendingChunk.status, 200, pendingChunk.body);
assert.deepEqual(
  Buffer.from(JSON.parse(pendingChunk.body).fields.payload.bytesValue, 'base64'),
  chunks[0],
);
await expectStatus("partner cannot read another member's unpublished chunk", 403,
  `couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, {uid: 'bob'});
await expectCommit('identical retry cannot overwrite immutable chunk', 403, 'alice', [
  chunkWrite(cid, assetId, 0, chunks[0]),
]);
console.log('PASS owner can verify an identical pending chunk without overwriting it');

const missingId = '11111111111111111111111111111111';
await expectCommit('manifest cannot publish before chunks exist', 403, 'alice', [
  manifestWrite(cid, missingId, imageFixture, chunks),
]);
await expectCommit('oversized chunk rejected', 403, 'alice', [
  chunkWrite(cid, '22222222222222222222222222222222', 0,
    Buffer.alloc(262145, 0)),
]);
await expectCommit('invalid MIME type rejected', 403, 'alice', [
  manifestWrite(cid, '33333333333333333333333333333333', imageFixture, chunks, {
    mimeType: string('image/gif'),
  }),
]);
await expectCommit('invalid purpose rejected', 403, 'alice', [
  manifestWrite(cid, '44444444444444444444444444444444', imageFixture, chunks, {
    purpose: string('arbitrary'),
  }),
]);
await expectCommit('invalid checksum shape rejected', 403, 'alice', [
  manifestWrite(cid, '55555555555555555555555555555555', imageFixture, chunks, {
    sha256: string('not-a-sha256'),
  }),
]);
await expectCommit('mismatched chunk byte total rejected', 403, 'alice', [
  manifestWrite(cid, '88888888888888888888888888888888', imageFixture, chunks, {
    chunkByteCounts: {arrayValue: {values: chunks.map(() => integer(1))}},
  }),
]);

await expectCommit('manifest is published after validated chunk', 200, 'alice', [
  manifestWrite(cid, assetId, imageFixture, chunks),
]);
await expectCommit('manifest cannot be overwritten', 403, 'bob', [
  manifestWrite(cid, assetId, imageFixture, chunks),
]);
await expectStatus('partner reads published manifest', 200,
  `couples/${cid}/mediaPocAssets/${assetId}`, {uid: 'bob'});
await expectStatus('outsider cannot read chunk', 403,
  `couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, {uid: 'mallory'});
await expectStatus('partner can read authorized chunk', 200,
  `couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, {uid: 'bob'});
const retryRead = await request(
  `couples/${cid}/mediaPocAssets/${assetId}/chunks/0`, {uid: 'alice'});
assert.equal(retryRead.status, 200, retryRead.body);
assert.deepEqual(
  Buffer.from(JSON.parse(retryRead.body).fields.payload.bytesValue, 'base64'),
  chunks[0],
  'a retry can reuse an identical persisted chunk without overwriting it',
);
console.log('PASS retry identifies identical persisted chunk without overwriting it');

const manifestPath = `couples/${cid}/mediaPocAssets/${assetId}`;
const manifestResult = await request(manifestPath, {uid: 'alice'});
assert.equal(manifestResult.status, 200, manifestResult.body);
const manifestJson = JSON.parse(manifestResult.body);
const downloadStartedAt = performance.now();
const chunkResults = await Promise.all(chunks.map((_, index) =>
  request(`${manifestPath}/chunks/${index}`, {uid: 'alice'})));
for (const result of chunkResults) assert.equal(result.status, 200, result.body);
const downloaded = Buffer.concat(chunkResults.map((result) =>
  Buffer.from(JSON.parse(result.body).fields.payload.bytesValue, 'base64')));
const downloadedHash = createHash('sha256').update(downloaded).digest('hex');
assert.equal(Number(manifestJson.fields.byteCount.integerValue), downloaded.length);
assert.equal(manifestJson.fields.sha256.stringValue, downloadedHash);
assertMagicBytes(downloaded, manifestJson.fields.mimeType.stringValue);
console.log('PASS downloaded bytes match manifest count, SHA-256, and image signature');
console.log(`METRIC 1 MiB four-chunk download: ${(performance.now() - downloadStartedAt).toFixed(1)} ms (emulator, local)`);
const corruptedDownload = Buffer.from(downloaded);
corruptedDownload[500] ^= 1;
assert.notEqual(createHash('sha256').update(corruptedDownload).digest('hex'), downloadedHash);
console.log('PASS downloaded corruption is detected by client-side SHA-256 verification');

const abortedId = '66666666666666666666666666666666';
await expectCommit('interrupted upload leaves unpublished orphan chunk', 200, 'alice', [
  chunkWrite(cid, abortedId, 0, chunks[0]),
]);
await expectStatus('partner cannot read an orphan chunk', 403,
  `couples/${cid}/mediaPocAssets/${abortedId}/chunks/0`, {uid: 'bob'});
await expectStatus('unpublished orphan is not readable as an asset manifest', 404,
  `couples/${cid}/mediaPocAssets/${abortedId}`, {uid: 'alice'});
await expectCommit('authorized orphan chunk cleanup', 200, 'alice', [{
  delete: name(`couples/${cid}/mediaPocAssets/${abortedId}/chunks/0`),
}]);

const dishonestHashId = '77777777777777777777777777777777';
await expectCommit('prepare checksum-limit demonstration chunks', 200, 'alice', [
  ...chunks.map((chunk, index) =>
    chunkWrite(cid, dishonestHashId, index, chunk, chunks.length)),
]);
await expectCommit('rules accept a well-formed but dishonest SHA-256 claim', 200, 'alice', [
  manifestWrite(cid, dishonestHashId, imageFixture, chunks, {
    sha256: string('0'.repeat(64)),
  }),
]);
console.log('LIMITATION Security Rules cannot recompute SHA-256; integrity must be checked by trusted code.');
await expectCommit('remove integrity-limit demonstration asset', 200, 'alice',
  deleteAssetWrites(cid, dishonestHashId, chunks.length));

const invalidImage = Buffer.from('not a PNG image');
const invalidImageId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
await expectCommit('prepare file-signature-limit demonstration chunk', 200, 'alice', [
  chunkWrite(cid, invalidImageId, 0, invalidImage),
]);
await expectCommit('rules accept invalid image bytes with an allowed MIME label', 200, 'alice', [
  manifestWrite(cid, invalidImageId, invalidImage, [invalidImage]),
]);
console.log('LIMITATION Image signature checks are not enforceable by these Rules.');
await expectCommit('remove file-signature-limit demonstration asset', 200, 'alice',
  deleteAssetWrites(cid, invalidImageId, 1));

await expectCommit('asset delete and all chunk cleanup are atomic', 200, 'alice',
  deleteAssetWrites(cid, assetId, chunks.length));
await expectStatus('deleted asset is no longer readable', 404, manifestPath, {uid: 'bob'});

const revocationId = '99999999999999999999999999999999';
await expectCommit('prepare retained asset for unlink test', 200, 'alice',
  chunks.map((chunk, index) =>
    chunkWrite(cid, revocationId, index, chunk, chunks.length)));
await expectCommit('publish retained asset for unlink test', 200, 'alice', [
  manifestWrite(cid, revocationId, imageFixture, chunks),
]);

await expectCommit('seed revocation for former partner', 200, null, [
  set(`couples/${cid}`, {
    memberIds: {arrayValue: {values: [string('alice')]}},
  }),
  set('users/bob', {coupleId: {nullValue: null}}),
], true);
await expectStatus('former partner denied immediately after unlink', 403,
  `couples/${cid}/mediaPocAssets/${revocationId}`, {uid: 'bob'});
await expectStatus('former partner denied chunk after unlink', 403,
  `couples/${cid}/mediaPocAssets/${revocationId}/chunks/0`, {uid: 'bob'});
await expectStatus('unpaired former couple member also denied', 403,
  `couples/${cid}/mediaPocAssets/${revocationId}`, {uid: 'alice'});
await expectStatus('admin confirms inaccessible asset still exists', 200,
  `couples/${cid}/mediaPocAssets/${revocationId}`, {admin: true});
await expectCommit('admin cleans up asset after unlink', 200, null,
  deleteAssetWrites(cid, revocationId, chunks.length), true);
