# Build 7 release readiness

> **Superseded:** This detailed assessment records the earlier proposal that
> required private media. The current Minimum Viable Release decision accepts
> the existing public Cloudinary delivery model and is documented in
> [Build 7 MVR readiness](BUILD7_MVR_READINESS.md). Treat the private-media
> release gates and checklist below as historical, not as current requirements.

**Release decision: BLOCKED — private media delivery is required.** Public
Cloudinary URLs are not accepted for Ourly Build 7. Version remains `2.0.1+6`.
No backend or Firestore Rules were deployed, and no app artifact, version,
release manifest, or production data was changed. Local Worker prototype code
and documentation changes remain in the worktree only.

## Private-media status under strict free-only policy

**Release decision remains BLOCKED.** Cloudflare R2 is abandoned as a release
option because documented setup requires an R2 subscription checkout and a
monthly billing account. Local R2 routes are retained as inactive experimental
code: `PRIVATE_MEDIA_ENABLED` is not set, those routes are rejected by default,
and no R2 binding or bucket exists. Do not provision, enable, or deploy this
prototype under the current decision.

- The retained experimental code validates Firebase authentication/account
  status, couple membership, media purpose/type/signature/size, and streams
  data under opaque IDs. It returns no public object URL.
- Its download route checks current membership and ownership on each request,
  with private/no-store and range responses. These behaviors have only mock
  test evidence and are not approved for deployment.
- This inactive prototype includes an experimental Firestore usage counter,
  but it cannot make R2's account-level billing guarantee.
- The experimental route checks disabled/revoked account status. A copied
  Firebase ID token can remain usable after client logout until expiry unless
  refresh tokens are revoked.
- No media delete route or automatic orphan cleanup exists. Failed writes are
  accounted for when an object may remain, and such objects require manual
  reconciliation. Deletion must wait for asset-reference tracking and a
  separately approved cleanup policy.
- No R2 binding, download limiter, bucket, payment setup, or production resource
  was created. `PRIVATE_MEDIA_ENABLED` is intentionally unset, so these routes
  default to 404.
- Flutter still uploads Cloudinary assets and renders direct URLs. No private
  asset-ID fields or authenticated image loading have been integrated. Existing
  media and Cloudinary references remain unchanged.
- Cloudflare Workers KV is included in the Workers Free plan, with 1 GB
  storage, 100,000 reads/day, and 1,000 writes/deletes/list operations per day;
  values are limited to 25 MiB. Free-plan quota excesses fail rather than
  incurring usage charges. The current account plan and no-payment requirement
  for creating a namespace have not been verified. See
  [KV pricing](https://developers.cloudflare.com/kv/platform/pricing/) and
  [KV limits](https://developers.cloudflare.com/kv/platform/limits/).
- Cloudflare R2's published allowance does not meet the no-checkout policy:
  setup requires an R2 subscription checkout and a monthly billing account.
  R2 is excluded regardless of its included free allowance. See
  [R2 pricing](https://developers.cloudflare.com/r2/pricing/) and
  [R2 setup](https://developers.cloudflare.com/r2/get-started/).

## Security findings

- Firestore data is restricted to authenticated owners or current couple
  members. Location writes are owner-only, schema-bounded, server-timestamped,
  and readable only by current members.
- FCM tokens and notification preferences live in owner-only user documents.
  The notification Worker verifies Firebase ID-token signatures and claims,
  re-checks both users' current couple membership, validates the source event,
  bounds request size, and deduplicates delivery.
- Chat and activity data are plaintext in Firestore. They are not end-to-end
  encrypted. Adding E2EE requires an approved key-management and migration plan.
- The new `/media/sign` Worker path verifies Firebase ID tokens, checks current
  two-person couple membership through Firestore, fixes Cloudinary parameters
  server-side, limits file types/sizes, applies a per-UID Cloudflare rate limit,
  and validates Cloudinary's response. The Cloudinary API secret is read only
  from a Worker secret. The Flutter rollout is opt-in via
  `OURLY_SIGNED_MEDIA_UPLOADS=true`; the legacy unsigned path remains the
  default until the new Worker has been configured, deployed, and tested.
- Signed uploads still use Cloudinary's public `upload` delivery type. This
  prevents untrusted clients from reusing the unsigned preset but does **not**
  protect image/video/audio URLs from anyone who obtains them. Existing assets
  are not migrated, renamed, or deleted. No authenticated Cloudinary delivery
  entitlement or delivery proxy is configured or verified for this account.
  Private delivery is a release requirement; the unsigned compatibility path
  and public delivery must not be treated as release-safe.
- New signed-upload records retain Cloudinary `public_id` metadata so future
  cleanup can be implemented. Firestore deletion/replacement does not currently
  delete Cloudinary assets; uploads followed by a Firestore write failure can
  become orphans. No assets or Firestore references were cleaned up.
- App Lock uses Android device authentication. Its enabled flag is not a secret;
  queued unsent chat payloads use secure storage. App Lock does not encrypt
  Firestore data or public Cloudinary assets.

## Cloudinary privacy decision: BLOCKED

**Do not accept public Cloudinary URL exposure for Build 7.** The signed-upload
implementation is useful upload-authority hardening, but it still stores and
delivers public Cloudinary URLs. Existing media remains untouched and public
until an approved migration changes that state; no access change, migration,
or deletion has been performed.

Cloudinary's docs distinguish public `upload`, `private`, and `authenticated`
delivery. Signed URLs for private/authenticated assets are bearer links and
Cloudinary warns they can be shared. Its Free plan is advertised at $0 with no
credit card; the public pricing page lists “Authentication Options” on
Advanced. Free-plan entitlement to private/authenticated delivery and proxy
restrictions remain unverified. Do not rely on signed URLs as couple
authorization or assume the Free account can disable direct delivery.

Even if authenticated assets are available, the app must stop exposing
Cloudinary delivery URLs directly. A Worker proxy is acceptable only if
Cloudinary Free supports an origin delivery type that cannot be fetched
directly without a Worker-held signature. Verify that entitlement before
designing a proxy; a proxy in front of still-public assets is not private
media.

## Private-media alternatives under strict free-only policy

| Option | Free-tier evidence and access model | Main limitations for Ourly |
|---|---|---|
| Cloudinary authenticated assets behind the existing Worker | Cloudinary Free is advertised at $0 with no credit card; signed uploads exist. | Public `upload` URLs stay public. The pricing page puts “Authentication Options” on Advanced; private/authenticated delivery on this Free account is unverified. Signed delivery links are still shareable bearer URLs. |
| Cloudflare R2 private bucket plus Worker proxy | R2's published Standard free allowance includes 10 GB-month, 1 million Class A and 10 million Class B requests. | R2 setup requires subscription checkout and a monthly billing account, so it is excluded by this policy. The local R2 routes are retained but disabled. |
| Firebase Cloud Storage private access | Firebase Storage Rules integrate with Firebase Auth and support authenticated access. | Firebase explicitly requires Blaze to use or provision Storage buckets. Blaze violates the no-billing rule; excluded. |
| Supabase private Storage | Free plan advertises 1 GB storage, 5 GB egress, private buckets/RLS, and Firebase third-party auth integration. | The reviewed official docs do not confirm that provisioning requires no payment method. Projects pause after one week of inactivity. Do not provision until no-card eligibility is confirmed. |
| Firestore chunked binary storage | Uses the existing Standard/free-tier database, with reads protected by Firebase Auth and current-couple Rules. Quotas: 1 GiB stored, 20,000 writes/day, 50,000 reads/day, 10 GiB monthly egress. | A local trusted-Worker prototype now verifies uploads and restricts direct client writes. Cloudflare Free CPU compliance, Firestore service-account scope, and automatic orphan/unlink cleanup remain unverified or unimplemented. |
| Cloudflare Workers KV behind Worker | Included in Workers Free: 1 GB, 100,000 reads/day, 1,000 writes/deletes/list per day, 25 MiB per value. Worker can validate Firebase/current membership and proxy bytes; free quota excesses fail. | Current account plan and no-card namespace-creation requirement are unverified. 50 MiB media requires chunks; KV has eventual consistency and low write quotas. |
| Client-side encryption | Can prevent storage provider from reading plaintext when paired with private storage. | Encryption alone does not make public storage private. Key sharing, recovery, unlink-time rotation, local cache handling, and legacy migration are complex. Previously downloaded bytes/keys cannot be revoked. |

**Recommendation:** keep R2 abandoned. A local-only trusted Worker plus
Firestore Rules prototype now exists; it has not been deployed or integrated
into the app. It demonstrates a path to server-verified integrity without
Firebase Storage or billing, but is not ready for Flutter integration until
Cloudflare Free CPU behavior, IAM boundaries, and cleanup are resolved.

If Firestore's 1 GiB storage / 10 GiB monthly egress limits or document
fan-out do not fit, investigate Workers KV next, but only after confirming
Workers Free is already active and namespace creation does not request payment
details. Supabase is secondary and also requires verified no-card provisioning.
Client-side encryption can be considered as an added layer, not a substitute
for access-controlled storage. No private-media solution is integrated into
production; public URLs remain an unacceptable fallback.

## Client-writable Firestore chunked-media PoC (local emulator only)

- The read-only Firebase CLI metadata query identified `ourly-fefb7` as
  Firestore Native, Standard edition, `freeTier: true`. No database, billing,
  production Rules, production data, or app configuration was changed.
- The isolated rules file `firestore.media-poc.rules` and
  `firebase.media-poc.json` run against demo project `demo-ourly-media-poc` on
  local emulator port 8081. The existing `firestore.rules` and
  `firebase.json` are untouched by this PoC.
- Run locally with
  `$env:FIRESTORE_EMULATOR_HOST='127.0.0.1:8081'; firebase emulators:exec --config firebase.media-poc.json --only firestore --project demo-ourly-media-poc "node tools/test_firestore_media_poc.mjs"`.
  The script supplies emulator-only auth claims; no live Auth token or
  production Firebase request is used.
- Each asset uses a random-looking 32-hex asset ID at
  `couples/{cid}/mediaPocAssets/{assetId}`. Its manifest is immutable and
  published after the chunk docs exist. Binary chunks are immutable, at most
  256 KiB each, with at most four chunks and a 1 MiB total image limit.
  Only JPEG, PNG, and WebP metadata and the `memory`, `note`, and `bucketList`
  purposes are accepted by the rules.
- Before publication, only the uploading owner may read their own chunk to
  compare an ambiguous retry; the partner cannot read incomplete chunks.
  Duplicate writes cannot overwrite an existing chunk.
- Every manifest and chunk operation checks authentication, exactly two
  current `memberIds`, and `users/{uid}.coupleId == cid`. Chunk reads also
  require a published manifest and an in-range index. Document listing is
  denied. Membership revocation was tested by updating both couple membership
  and the former member's user pointer; the next manifest and chunk reads were
  denied while the asset still existed. The remaining single member is also
  denied because there is no longer a current two-person couple; the data then
  requires privileged cleanup.
- The emulator functional script generated a ~1 MiB PNG fixture, split it into
  four binary chunks, calculated SHA-256, checked downloaded byte count and
  checksum, checked corruption detection, exercised retries, missing chunks,
  malformed metadata, unauthorized access, unlink revocation, and deletion.
  The fixture is generated in memory; no image bytes are written to logs.
- **Security limitation confirmed by test in this earlier client-writable
  profile:** direct Firestore clients can bypass the test uploader's
  image-signature and SHA-256 checks. The emulator
  accepted invalid image bytes labeled `image/png` and a well-formed but
  dishonest 64-hex checksum. Security Rules validate bytes type, sizes,
  declared chunk count/length totals, MIME strings, and membership, but cannot
  recompute SHA-256 or inspect image file signatures. Integrity and format
  checks are therefore client-side correctness checks, not adversarially
  enforced security guarantees.
- Interrupted uploads leave orphan chunks without a published manifest.
  The uploader can delete chunks when it still knows the opaque ID; collection
  listing is denied, so an app that loses that ID cannot discover or clean the
  orphan. Deleting a known asset requires an atomic manifest-plus-chunks
  delete. No automatic TTL, inventory, reference-aware cleanup, or rate limit
  is implemented. A hostile client can consume the project's free quota and
  cause service denial even though quota overages do not auto-bill on this
  free-tier database.
- **Prototype maximum:** 1 MiB per image (four 256 KiB chunks) was exercised
  locally. It is a conservative protocol cap, not a demonstrated user-device
  limit or production performance guarantee. The measured emulator run took
  about 1.3 seconds for the four-chunk write batch (manifest write excluded)
  and 0.8 seconds for four parallel chunk reads (manifest read excluded).
  Local emulator latency is not representative of mobile networks; Flutter
  memory, rendering, and real-device performance were not tested.
- **Quota estimate** (conservative, no compression assumed after fixture
  creation): 20 shared 1 MiB images/month consume about 20 MiB of raw media
  storage, 100 document writes (four chunks plus one manifest per upload),
  and about 40 MiB of monthly egress if both partners download all images.
  Complete reads are 5 image docs per viewer. Including up to 14 membership
  and chunk-rule document access calls per upload and up to 15 document access
  calls per full download per viewer gives a conservative estimate of about
  880 read/access operations monthly for this scenario. Metadata, retries,
  partial uploads, other app Firestore traffic, caching, and document overhead
  are excluded. This is far below the Standard free quotas at low volume, but
  1 GiB storage holds at most roughly 1,024 maximum-size assets before
  metadata/other data overhead.
- This earlier client-writable profile is not suitable for private media.
  The trusted Worker prototype below moves verification and writes to the
  backend, but its runtime, IAM, and cleanup risks still block integration.
  Firestore does not provide end-to-end encryption; an authorized partner can
  copy plaintext, and unlink cannot revoke bytes already downloaded or cached.

## Trusted Worker media prototype (local only)

- `POST /media/firestore/upload` and `POST /media/firestore/delete` are isolated
  behind `PRIVATE_FIRESTORE_MEDIA_ENABLED=true`, which is not configured in
  `wrangler.toml`. Both routes default to 404. They use the existing Worker
  Firebase token/account checks, current-couple authorization, and rate-limit
  binding. Accepted purposes are `memory`, `notes`, and `bucket`; accepted
  formats are JPEG, PNG, and WebP only.
- Upload requests are limited to 1 MiB and validated against the actual
  `Content-Length`, format/container structure, image dimensions (12 MP
  maximum), and a server-computed SHA-256. Upload IDs are UUIDs; resulting
  asset IDs are opaque and deterministic per user/couple/purpose/upload ID.
  A retry with identical bytes returns the existing asset; changed bytes using
  the same upload ID conflict. The Worker writes up to four 256 KiB chunks,
  the verified manifest, and the per-user quota record in one Firestore commit.
  Failed/interrupted request bodies are rejected before any writes.
- The manifest snapshots the two current member IDs. Worker authorization
  requires current membership, and trusted-profile Rules recheck both current
  membership and the snapshot on every manifest/chunk read. Client manifest and
  chunk writes/deletes are denied. Emulator tests verify current partners,
  outsiders, cross-couple reads, immediate denial after unlink, denial to the
  remaining unpaired member, and denial when a new partner joins a retained
  couple ID.
- Per-user prototype caps are 25 MiB stored, 5 MiB uploaded/day, and 10
  uploads/day; the existing Worker rate-limit binding is 10 requests per
  60 seconds per UID. These are application caps, not independent Firestore
  service quotas. Quota records are updated with compare-and-set preconditions.
- The latest Worker suite passes 33 tests. It includes a maximum-size 1 MiB
  upload split into four chunks, byte-for-byte reconstruction, server checksum,
  quota accounting, atomic six-write publication, idempotent and concurrent
  retries, forged/signature-only payloads, dishonest checksums, expired and
  revoked identities, former partners, outsider/cross-couple access, quotas,
  and owner-only deletion. The trusted Rules emulator suite passes 22 checks,
  including no client writes and unlink/re-pair revocation. These are local
  mocks/emulator results, not a Cloudflare or production test.
- Image checks validate container structure and dimensions, not full image
  decoding or re-encoding. PNG CRCs and decompression are not verified; a
  structurally plausible malformed/polyglot payload may still be stored.
  The 1 MiB max-size test uses a valid PNG with a large ancillary text chunk;
  it proves size/chunk handling, not visual decoding.
- Cloudflare Workers Free documentation lists 100,000 requests/day, 128 MiB
  memory, a 100 MB request-body limit, 50 subrequests/request, and 10 ms CPU
  per invocation. A 1 MiB body is under body and memory limits; this handler
  makes fewer than 50 expected Google requests and writes at most six Firestore
  documents per upload. However, no Cloudflare-hosted measurement or reliable
  Free-runtime CPU-limit test was performed. Node test timing is not CPU
  evidence; JWT verification, account validation, hashing, chunk encoding, and
  request serialization still require a controlled Workers-runtime test before
  integration.
- Trusted Worker writes use a Google service-account OAuth token. Firestore
  Security Rules do not constrain service-account access; the existing
  credential's effective IAM permissions and blast radius have not been
  confirmed as least-privilege. Firestore IAM may grant access at database
  scope rather than just the media collections. Do not deploy until a dedicated
  identity/project boundary and credential rotation/incident plan are reviewed.
- Deletion is owner-only, current-member-only, and atomically removes a known
  asset's chunks, manifest, and quota charge. Atomic upload commits avoid
  partially published uploads; identical retry handles ambiguous successful
  commits. There is no scheduled inventory/sweeper, unlink-triggered cleanup,
  reference-aware deletion, or recovery of unknown IDs. Unlinked assets become
  unreadable immediately but remain stored and consume quota until an approved
  privileged cleanup process runs. Failed cleanup or stale quota records need
  reconciliation.
- Rules denial applies to new server-authorized reads; it cannot erase bytes
  already downloaded or guarantee removal from Firestore SDK offline caches.
  Flutter integration would need an explicit cache/sign-out/unlink policy and
  must not imply that relationship revocation erases a partner's prior copy.
- **Illustrative usage, not an account measurement:** 20 images/month at 1 MiB
  each use about 20 MiB of media storage, 120 Firestore writes (six per upload),
  and about 40 MiB egress if both partners download each image once. A download
  needs five media document reads (manifest plus four chunks), excluding
  membership-rule document reads, so 40 full downloads mean at least 200 media
  document reads. In addition, two users receiving one stationary five-minute
  location heartbeat continuously would produce about 576 location writes/day
  or 17,280 per 30-day month; continuously writing every 30 seconds would be
  5,760 writes/day for both users. These location scenarios exclude chat,
  activity, notifications, rule-dependent reads, and movement variation.
  Existing aggregate usage was not inspected, so combined quota headroom cannot
  be certified.
- Firestore can remain a low-volume candidate under the published free limits,
  but document fan-out, egress, free quota headroom, image decoding, and
  Workers CPU need real-device/staging evidence. No private-media endpoint is
  enabled, no production data or Rules were changed, and Flutter still uses
  Cloudinary. **Not ready for Flutter integration or release approval.**

### Required private-media implementation and migration steps

1. Confirm Cloudinary Free delivery-type entitlements read-only in the account
   or with support. Do not change existing assets or rely on a public URL
   proxy; proceed only if origin delivery is inaccessible without Worker-held
   authorization and this is available on the existing Free plan.
2. Keep the trusted Firestore Worker prototype local-only. First verify its
   CPU behavior on the Workers Free runtime, establish least-privilege
   credential boundaries, and implement a reference-aware cleanup/reconciliation
   process. Do not wire it into Flutter or production Rules yet. Keep R2 code
   disabled and do not create a bucket or enable billing.
3. Preserve emulator tests proving every client manifest/chunk read checks
   Firebase Auth and current membership, while all client writes remain denied.
   Verify removed partners and replacement partners are denied on the next
   online request before any production Rules deployment.
4. If the Firestore prototype does not fit free quotas, verify Workers KV
   account plan and no-payment namespace provisioning before requesting any
   resource creation. Test its 25 MiB value limit and eventual consistency.
   Do not activate R2, Firebase Storage/Blaze, or paid Cloudinary features.
5. Only after selecting and approving a viable private provider, update
   Firestore references to opaque asset IDs and wire chat, Memories, Notes,
   Bucket List, profile, and every preview/player to authenticated bytes.
   Never save reusable public or signed object URLs. Protect local caches on
   sign-out/unlink.
6. Prepare a separately approved, read-only inventory of each Cloudinary
   Firestore reference: document path, asset ID/public ID, URL, media type,
   purpose, owner/couple, and byte size. Resolve duplicates and missing
   references before copying. For each copy, record a stable mapping and
   source/destination SHA-256; verify bytes and metadata before atomically
   changing the Firestore reference. Retain source assets and the old-to-new
   mapping until rollback expires. Do not migrate, delete, or de-publicize any
   asset without separate approval. Historical links, downloaded copies, and
   intermediary caches may remain accessible; release stays blocked while
   in-scope media has public delivery.
7. Test current partners, outsiders, former partners, removed/unlinked users,
   disabled/revoked accounts with still-valid ID tokens, expired tokens,
   direct-provider access, stale cache entries, retries, deletion, and orphan
   cleanup. Prove that revocation blocks new requests immediately; no design
   can revoke bytes already downloaded by an authorized user.

Provider references: [Cloudinary media access](https://cloudinary.com/documentation/control_access_to_media),
[Cloudinary pricing](https://cloudinary.com/pricing),
[R2 pricing](https://developers.cloudflare.com/r2/pricing/),
[R2 setup checkout requirement](https://developers.cloudflare.com/r2/get-started/),
[R2 public bucket behavior](https://developers.cloudflare.com/r2/buckets/public-buckets/),
[R2 presigned URLs](https://developers.cloudflare.com/r2/api/s3/presigned-urls/),
[Workers KV pricing](https://developers.cloudflare.com/kv/platform/pricing/),
[Workers KV limits](https://developers.cloudflare.com/kv/platform/limits/),
[Firestore quotas](https://firebase.google.com/docs/firestore/quotas),
[Firestore data types](https://firebase.google.com/docs/firestore/manage-data/data-types),
[Flutter Firestore Blob](https://pub.dev/documentation/cloud_firestore/latest/cloud_firestore/Blob-class.html),
[Firebase Storage security rules](https://firebase.google.com/docs/storage/security),
[Firebase Storage billing requirements](https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024),
[Firebase pricing](https://firebase.google.com/pricing),
[Supabase Storage access control](https://supabase.com/docs/guides/storage/security/access-control),
[Supabase Firebase Auth integration](https://supabase.com/docs/guides/auth/third-party/firebase-auth),
[Supabase pricing](https://supabase.com/pricing).

## Upload implementation and validation status

- Worker endpoint: `POST /media/sign`; accepted purposes are profile, chat,
  memory, and bucket-list. It issues fixed signatures for image, video, and
  recorded audio uploads. Cloudinary signed presets must enforce 10 MiB image
  and 50 MiB video/audio limits and the strict format allowlists documented in
  `CLOUDFLARE_NOTIFICATIONS_SETUP.md`.
- Worker verifies token signature, audience, issuer, and expiry; shared uploads
  require the UID to be one of exactly two current members and the user and
  partner documents to point to the same couple. Profile uploads are scoped to
  the authenticated UID. The Worker signs only fixed Cloudinary API parameters
  and returns a short parameter set; the Flutter client uploads directly to
  Cloudinary and validates the returned ID, resource type, format, size,
  timestamp, and URL before saving references.
- Upload retries reuse the same random per-attempt ID and server-generated
  public ID. This avoids duplicate asset IDs on ambiguous retry outcomes, but
  does not prevent an orphan if the later Firestore write fails.
- Worker unit tests are local mocks; they do not prove Cloudinary credentials,
  account restrictions, worker bindings, Firebase emulator behavior, or
  production quotas. No real Cloudinary upload was attempted.
- The signed path is staged behind the compile-time option described above.
  It is not private-media ready and must not be enabled for release. Replacing
  it with an approved private upload/delivery flow is a prerequisite to release.

## Local validation evidence

- Cloudflare Worker tests: the current suite passes **33 tests**, including
  Cloudinary signing compatibility, disabled experimental endpoints, private
  R2 mock behavior, trusted Firestore uploads/deletes, auth and membership
  denials, quotas, retries/concurrency, and an exact 1 MiB four-chunk upload.
  These tests mock Google APIs and do not prove live Cloudflare CPU limits,
  credentials, bindings, or Firebase behavior.
- Cloud Functions unit tests: 7 passed.
- Firestore emulator tests passed for chat, Couple Activities, shared UI
  rules, and Watch Together. Chat and Bucket List cases also verified that
  valid Cloudinary asset metadata is accepted and cross-purpose public IDs are
  rejected.
- The earlier client-writable image-only Firestore media PoC ran 43
  functional/security assertions against the local emulator with
  `firebase.media-poc.json`; it verified auth, couple scoping, unlink revocation,
  bounded chunks, manifest publication, client-side checksum verification,
  partial upload cleanup, and deletion. Two limitation probes confirm Rules
  accept invalid image bytes and cannot enforce a truthful SHA-256 claim from
  an untrusted client in that profile.
- The latest trusted Rules profile passes **22 emulator checks** with
  `firebase.media-trusted-poc.json`, including current-member manifest/chunk
  reads, denied client listing/writes/deletes, outsider and cross-couple
  denials, immediate former-partner denial, and re-pair protection. This tests
  Rules separately from the Worker; it is not a live Worker-to-Firestore test.
- The Worker tests additionally verify the 1 MiB endpoint path splits the
  payload into four 256 KiB chunk documents and publishes those chunks,
  manifest, and quota document in one mocked six-write commit. A full image
  decode is not part of the assertion.
- Local emulator timing for the ~1 MiB generated PNG was about 1.3 seconds for
  the four-chunk batch and 0.8 seconds for parallel chunk reads; manifest
  requests and mobile network/device cost are excluded.
- `git diff --check` completed without whitespace errors after the R2 Worker
  changes.
- Flutter analysis, the full Flutter test suite, and a debug APK build remain
  unverified: Flutter is not available on PATH, and the available VS Code test
  discovery reported no runnable tests (three skipped). The DTD had no active
  Flutter app, so a hot restart and post-change device retest could not run.
- No real Cloudinary upload or live account/preset/rate-limit validation was
  performed. No new APK was built or scanned; the Cloudinary API secret was
  not provided, and source references are limited to Worker secret bindings,
  test-only values, and setup documentation.
- The R2 binding and download limiter are not configured; no bucket has been
  created. The Firestore chunked-media code is isolated to demo emulator
  configuration and is not deployed or integrated. Flutter private-media
  integration and authenticated rendering are not implemented.

## Background location privacy model

24/7 sharing requires an explicit in-app opt-in after foreground location has
been granted. On Android versions that distinguish background access, the user
is shown a rationale before opening system settings for “Allow all the time.”
Sharing uses balanced accuracy, 25 m movement filtering, 30-second requested
stream intervals, and a five-minute stationary refresh. Firestore accepts only
recent captures and the UI expires records after six minutes.

The Android foreground service has an ongoing notification and supports normal
background/minimized and screen-locked operation. Android/OEM battery policy may
stop it. The current geolocator service remains tied to the application Flutter
engine, so removal from Recents is device-dependent; process termination and
force-stop are not supported. A force-stopped app cannot restart itself until
the user launches it again.

## Required configuration and deployment order

- **Do not deploy the staged Cloudinary signing endpoint as a release fix.**
  It still delivers public URLs. First approve and implement private delivery,
  verify token-revocation behavior, and approve the existing-asset migration.
- Android permissions: coarse/fine location, background location, foreground
  service, foreground-service location, and notifications on Android 13+.
- R2 is excluded by the no-subscription-checkout rule. The local routes are
  feature-gated and not bound to a bucket.
- Retain the existing Google service-account secrets only in backend secrets
  for Firestore membership reads. The staged Worker checks Firebase account
  disabled/`validSince` status through Identity Toolkit; verify this behavior
  in staging. Do not expose Cloudinary secrets, R2 credentials, or signed
  object URLs to Flutter.
- Update Firestore rules/schema for opaque asset IDs and couple/purpose
  ownership before wiring new app reads/writes. Keep the legacy Cloudinary
  fields readable during an approved migration window; do not make direct
  Cloudinary URLs the permanent fallback.
- Next implementation step: resolve Cloudflare Free CPU compliance, service
  account least privilege, cleanup/reconciliation, and quota headroom for the
  trusted local prototype. If it fails quota/performance criteria, verify
  Workers KV no-card provisioning before any resource request. No resource
  creation, deployment, or production-data change is authorized.
- Local Firestore Rules and backend changes must be reviewed against project
  `ourly-fefb7` before deployment. No deployment is performed as part of this
  preparation.

## Rollout, rollback, and release checklist

1. Keep R2 experimental routes disabled. Keep Firestore media routes disabled
   and local-only; validate trusted upload integrity, Workers CPU, free quota
   headroom, cleanup, and current-member-only access before any integration.
2. Approve the private-media architecture and a per-asset migration/rollback
   plan. Keep production assets and references unchanged until that approval.
3. If the emulator proof of concept passes, review it and request explicit
   approval before changing production rules or wiring the app. Implement
   bounded retries and reference-aware orphan cleanup before rollout.
4. Migrate existing media only after separate approval: verify private copies
   and checksums, update references, then block the old public paths. Keep a
   rollback mapping; do not release while any in-scope media remains publicly
   readable.
5. After implementation and migration pass tests, obtain separate approval
   before backend deployment, Android device testing, version `2.0.2+7`,
   release APK creation, or update-manifest changes.
6. If private-media upload or delivery fails, block the release and keep the
   previous approved app version. Do not fall back to unsigned/public uploads.
   Restore Firestore Rules independently only if regressions require it; never
   delete or roll back production media/data without approval.

- [ ] Confirm Cloudinary account entitlements and choose/approve the private
  media architecture and migration plan.
- [ ] Verify Worker secrets are absent from git, Flutter build inputs, APK, and
  release manifest; verify an authorized private upload and a denied upload.
- [ ] Verify expired/invalid ID tokens, outsider and former-member requests,
  revoked accounts with still-valid tokens, arbitrary upload fields,
  unsupported formats, over-limit files, and rate limits fail closed.
- [ ] Verify retries do not create duplicates, invalid media responses are not
  saved to Firestore, and failed writes/deletions do not leave untracked
  private objects.
- [ ] Verify migrated existing media renders through the authenticated gateway
  and its former public URL is no longer accessible.
- [ ] Verify removal/unlink blocks new reads immediately and record that bytes
  already downloaded by a user cannot be revoked.
- [ ] Run Flutter analysis, all Flutter tests, debug APK build, Firestore
  emulator rule tests, Worker tests, and `git diff --check`.
- [ ] Re-run Android device acceptance for attachment uploads and playback.
- [ ] Proposed version only after approval: `2.0.2+7`. Update both
  `pubspec.yaml` and `updates/release.json` only after approval and after
  producing/testing the exact signed release APK. The manifest must then use
  the new version/build, APK URL, SHA-256, release notes, and approved minimum
  supported build. No manifest values have been changed.

## Existing device acceptance checklist

- Grant foreground location, read the rationale, then grant “Allow all the
  time”; verify sharing does not begin until the final explicit Share 24/7 tap.
- Verify the ongoing notification is visible, then minimize the app and lock
  the screen for at least ten minutes while changing location.
- Verify the partner sees movement updates and stationary freshness without
  duplicate pins or rapid writes.
- Stop sharing from Ourly; confirm the service notification ends and the partner
  immediately sees sharing off (or the marker expires when offline).
- Re-enable, restart the app normally, and confirm consent resumes. Then revoke
  Android permission, sign out, delete/unlink an account, and confirm publishing
  stops in every case.
- Swipe the task from Recents and document device/OEM behavior. Force-stop from
  Android settings and confirm no claim is made that updates continue.
- Verify permanent Home distance placement, full-screen map access, notification
  unread/read transitions, themes, App Lock, offline/reconnect, and battery use.
