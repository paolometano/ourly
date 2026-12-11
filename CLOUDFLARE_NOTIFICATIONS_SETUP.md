# Ourly Cloudflare Notifications Setup

This guide describes the Cloudflare Workers Free notification delivery path for
Firebase project `ourly-fefb7`. The Worker and app integration are implemented,
but nothing was deployed as part of this change.

## Delivery flow

1. After a message, plan, note, or memory is successfully committed to Firestore,
   the signed-in Flutter client sends the Worker only the couple ID, collection
   kind, and new document ID.
2. The Worker verifies the Firebase ID token signature against Google's
   rotating Secure Token JWKS and checks its Firebase issuer, project audience,
   expiry, issue time, and subject. Like ordinary offline JWT verification, it
   does not query Firebase Auth for token revocation; a disabled or revoked
   account's otherwise-valid ID token may remain usable until it expires.
3. Using a dedicated Google service account held only as Worker secrets, it
   loads the couple, the authenticated user's profile, the Firestore event, and
   the other member's profile. It requires a two-member couple, matching
   `coupleId` values, a recent server-created event, and an author ID equal to
   the token subject. The client cannot choose a recipient, title, or message
   body.
4. The Worker reads the recipient's notification preferences and FCM tokens,
   claims a stable per-event notification document using Firestore preconditions,
   then sends an FCM HTTP v1 notification-plus-data message. It writes a
   server-only notification record; clients remain unable to create or change
   notification content under the existing Firestore rules.
5. The notification document ID is SHA-256 of the same event path used by
   `functions/index.js`. If an existing Cloud Function is still deployed, both
   senders contend on that same record and its delivery lease to prevent normal
   duplicate sends.

The Flutter client calls the Worker at:

`https://ourly-notifications.paomedelmetano.workers.dev/deliver`

Override the endpoint for local/staging builds with
`--dart-define=OURLY_NOTIFICATION_WORKER_URL=https://.../deliver`.

## Prerequisites and IAM

- A Cloudflare account with the existing `ourly-notifications` Worker in the
  `paomedelmetano.workers.dev` zone.
- Node.js and Wrangler (`npx wrangler`).
- Google Cloud access to create a dedicated service account in `ourly-fefb7`.
- The Firestore database and Firebase Cloud Messaging HTTP v1 API enabled for
  the project.
- The service account must be permitted to read and write the documents needed
  by the Worker and send FCM messages. Grant the narrowest project roles
  available for Firestore data access (`roles/datastore.user`) and FCM sending
  (`roles/firebasecloudmessaging.admin`). Do not use a project owner key.

Firestore Security Rules do not constrain service-account access. The Worker
therefore validates every source event, couple, actor, recipient, preference,
and document path before using its privileged credentials. Keep the service
account dedicated to this Worker and rotate its key if it is ever exposed.

## Configure Worker secrets securely

The Worker uses these secret bindings:

- `GOOGLE_SERVICE_ACCOUNT_EMAIL`: dedicated service account's `client_email`.
- `GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY`: that account's PKCS#8 `private_key`.

Set each through Wrangler's secret prompt while authenticated to the Cloudflare
account that owns the existing Worker:

```powershell
cd cloudflare\notifications
npx wrangler secret put GOOGLE_SERVICE_ACCOUNT_EMAIL
npx wrangler secret put GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY
```

Paste the matching value from the downloaded service-account JSON only into
Wrangler's prompt. Do not put the key in `wrangler.toml`, Flutter code,
`.env` files, command-line arguments, source control, CI logs, or this guide.
delete the downloaded JSON securely after the Worker secret has been set.
Neither the service-account credentials nor Firebase API key are included in
the app. The notification and Cloudinary signing paths do not use a Firebase
Web API key; the staged private-media account-status check does and is
documented separately below.

`wrangler.toml` contains only the public Firebase project ID. The Worker
automatically permits the corresponding default Firebase Hosting origins
(`https://ourly-fefb7.web.app` and
`https://ourly-fefb7.firebaseapp.com`) plus local `http://localhost` origins
with dynamic ports. For any custom deployed web origin, add the exact origin to
`[vars]` in `wrangler.toml`, for example:

```toml
CORS_ALLOWED_ORIGINS = "https://ourly.example.com"
```

For multiple custom origins, use a comma-separated list of exact origins
(scheme and host, with a port only when applicable). Wildcards and `null`
origins are not allowed. CORS is not authentication: `/deliver` still requires
a valid Firebase ID token and independently validates Firestore membership
and event authorization.

Confirm Wrangler is authenticated to the expected Cloudflare account and that
the existing Worker name matches before any deployment. **Do not run
`wrangler deploy` without explicit approval.** A secret change or Worker
deployment was not made for this task.

## Signed Cloudinary media uploads (staged; not deployed)

**Release gate:** this endpoint still produces public-delivery URLs. Do not
enable it for Build 7 release traffic or treat it as private media. Release is
blocked until authenticated delivery is implemented and existing media has an
approved migration plan.

`POST /media/sign` is implemented on this same Worker. The client sends only
its Firebase ID token, a fixed-purpose tag, couple ID when applicable, media
type, and a random retry ID. The Worker re-verifies the token, reads the
user/couple membership from Firestore, rate-limits by Firebase UID, generates a
server-owned public ID, and signs a fixed Cloudinary request using its API
secret. The response provides a constrained signature and named upload preset;
it never returns the secret or accepts client-selected Cloudinary parameters.
The Flutter client uploads directly to Cloudinary and validates the returned
URL, public ID, resource type, format, size, and timestamp before writing any
Firestore reference.

Configure these three **signed** Cloudinary upload presets before enabling the
signed client path. They must not be unsigned, must not apply transformations
or change the folder/public ID, and must enforce the exact server-returned file
limits and formats:

| Preset | Resource | Maximum | Allowed formats |
|---|---|---:|---|
| `ourly_signed_image` | image | 10 MiB | jpg, jpeg, png, webp |
| `ourly_signed_video` | video | 50 MiB | mp4, mov, webm, 3gp |
| `ourly_signed_audio` | video | 50 MiB | m4a, mp3, wav, aac, mp4 |

The API key is returned to the authenticated client as a public identifier;
the API secret is never returned. `CLOUDINARY_CLOUD_NAME` is a public account
identifier in `wrangler.toml`. Configure the API key and secret as Worker
secrets using Wrangler's prompts (never pass values on the command line):

```powershell
cd cloudflare\notifications
npx wrangler secret put CLOUDINARY_API_KEY
npx wrangler secret put CLOUDINARY_API_SECRET
```

The rate limiter is configured for 10 signing requests per UID per 60 seconds.
Cloudflare documents rate-limit binding thresholds per Cloudflare location and
warns that requests may exceed the threshold; it is an abuse-control layer, not
a globally exact quota. Confirm binding availability and Cloudinary preset
restrictions in the actual accounts during deployment.

The Flutter signed path is gated. The endpoint hardens upload authority only;
it does not satisfy Ourly's private-media release requirement. Do not deploy or
enable this path for release until a private-delivery design, migration plan,
and revocation tests are approved. For isolated staging tests only, the
Flutter path can be gated with
`--dart-define=OURLY_SIGNED_MEDIA_UPLOADS=true`; override its endpoint with
`--dart-define=OURLY_MEDIA_WORKER_URL=https://.../media/sign` when needed.
The app currently retains the existing unsigned compatibility path by default;
that path is not acceptable as a release fallback.

The endpoint uses Cloudinary's public `upload` delivery type. Signed upload
protects upload authority, not access to delivered assets: the returned URL is
still public. No Cloudinary account plan or authenticated-delivery entitlement
has been verified. A privacy-preserving delivery proxy is not implemented, and
existing public URLs remain unchanged. Replacing/deleting Firestore references
does not delete Cloudinary assets; returned `public_id` values are retained to
support future cleanup, but no cleanup job is configured.

## Flutter Web Firebase Messaging

`web/firebase-messaging-sw.js` initializes Firebase Messaging with the public
web app configuration from `DefaultFirebaseOptions.web` and uses the Firebase
JavaScript SDK version matched to the installed FlutterFire web SDK. FlutterFire
registers this worker from `getToken()`; `web/index.html` intentionally does
not register a second copy. Firebase Web API/app configuration is public client
configuration; never place the service-account email/private key in the web
app.

Build the web app and publish the contents of `build/web` to the web host's
static document root. Confirm `/firebase-messaging-sw.js` returns worker
JavaScript with a JavaScript content type, not the SPA's `index.html`. The
repository's `firebase.updates.json` publishes the separate `updates` directory
for release metadata; it is not a Flutter web app hosting configuration.

To enable web push, copy the **Web Push certificates / Key pair** public VAPID
key from Firebase Console → Project settings → Cloud Messaging and pass it at
build time:

```powershell
flutter run -d chrome --web-port 5000 --dart-define=FIREBASE_WEB_VAPID_KEY=YOUR_PUBLIC_VAPID_KEY
flutter build web --release --dart-define=FIREBASE_WEB_VAPID_KEY=YOUR_PUBLIC_VAPID_KEY
```

The key is a public browser key, not the private Firebase service-account key.
`OurlyNotifications` passes it and `firebase-messaging-sw.js` to
`FirebaseMessaging.getToken()` only on web; native Android token registration
remains unchanged. Users must grant browser notification permission. Web push
requires HTTPS in deployment; localhost is permitted for development. Add any
custom deployed web origin to `CORS_ALLOWED_ORIGINS` before browser requests to
the Worker can succeed.

## Manual deployment commands (not run)

After receiving approval and setting the exact production origin and secrets:

```powershell
cd cloudflare\notifications
npx wrangler deploy
cd ..\..
flutter build web --release --dart-define=FIREBASE_WEB_VAPID_KEY=YOUR_PUBLIC_VAPID_KEY
firebase deploy --only hosting
```

These commands deploy the Worker and Hosting site. They do not deploy Firestore
rules, Cloud Functions, or an APK. No command above was run as part of this
change.

## Local automated tests

From the repository root:

```powershell
node --test cloudflare\notifications\worker.test.mjs
```

The tests create ephemeral signing keys and mock Google's JWKS, OAuth, and
Firestore. They cover token signature/claim validation, committed-event author
verification, couple membership, preference filtering, unread-record creation,
stable notification IDs, upload signatures/parameters, invalid/expired tokens,
former-member/outsider denial, preset file-size/format restrictions, rate
limits, retry IDs, private R2 opaque uploads/downloads, byte-range delivery,
revoked accounts, streaming size enforcement, Class A/B and storage quota
caps, upload-failure accounting, and the absence of a media-delete endpoint. Flutter validates
Cloudinary upload responses before saving references. Tests do not contact the
production Worker, Cloudinary account, or Firebase project.

## Free-plan scope and limitations

- The Worker uses ordinary HTTPS requests, Web Crypto, and Firestore/FCM REST
  APIs. It needs no Cloud Functions, Cloud Scheduler, Firebase Admin SDK
  runtime, or Firebase Blaze billing. Firestore reads/writes and FCM use remain
  subject to the Firebase Spark quotas; Cloudflare requests/CPU/subrequest use
  remain subject to the current Workers Free limits.
- A delivery request performs several Firestore API calls and up to 20 FCM sends
  for the recipient's registered device tokens. The implementation caps tokens
  at 20 to stay within the Worker's subrequest budget. The Free CPU limit can
  change and is not verifiable without deployment; monitor Worker CPU
  measurements before relying on sustained production volume.
- There is no server-side Firestore create trigger on Spark. If the sender goes
  offline, the app is killed, or the request cannot reach Cloudflare after the
  Firestore write commits but before the client requests delivery, the Worker
  cannot know that the event occurred and no push will be sent. This is an
  inherent limitation of client-requested delivery without a server-side event
  source. Reopening the app does not currently scan historical events for
  missed delivery requests.
- A Firestore delivery lease and conditional writes prevent concurrent/replayed
  requests from normally sending twice. FCM and Firestore do not share a
  transaction: if FCM accepts a push but the Worker crashes before recording
  `sent`, a later retry after the lease expires can send it again. Failed sends
  are not automatically retried by a queue; a new authenticated delivery
  request is required. Stable Android notification tags make duplicates replace
  the same tray item where Android permits.
- The Worker sends notifications for newly created messages, plans, notes, and
  memories. Scheduled plan reminders formerly handled by the Cloud Scheduler
  function are not reproduced here; adding a periodic reminder scan needs a
  separate design and Firestore quota review.
- Android normal termination is different from Android Force Stop. Delivery
  may be suppressed after Force Stop until the app is opened again. Device
  testing is still required for background, terminated, notification-tap, and
  Android 13+ notification-permission paths.
- The Worker supports browser requests from local Flutter development
  (`http://localhost` with dynamic ports) and exact origins listed in
  `CORS_ALLOWED_ORIGINS`. This allowlist does not replace authentication or
  Firestore authorization.

## Inactive R2 experiment and strict free-only alternatives

The Worker source retains authenticated `POST /media/upload` and
`GET /media/object/{assetId}` as experimental R2 routes. They validate
Firebase/account status and current couple membership and stream objects
without returning R2 URLs. They are explicitly gated by
`PRIVATE_MEDIA_ENABLED=true`; this flag is absent from `wrangler.toml`, and
the routes return 404 by default. No R2 bucket, binding, payment setup, or
production resource was created.

**Do not enable or provision R2 under the current policy.** Cloudflare's
official setup requires an R2 subscription checkout and monthly billing
account, even though Standard storage has a monthly free allowance. This
fails the no-payment-method/no-checkout rule. See
[R2 setup](https://developers.cloudflare.com/r2/get-started/) and
[R2 pricing](https://developers.cloudflare.com/r2/pricing/).

Potential alternatives:

- **Firestore chunked binary media — preferred first proof of concept.** The
  existing project has Firebase Auth and Firestore Rules that can check live
  couple membership on every chunk. Firestore's documented free quotas are
  1 GiB stored, 20,000 writes/day, 50,000 reads/day, and 10 GiB monthly egress;
  documents are limited to 1 MiB. Store bounded binary `Blob` chunks and publish
  a manifest only after all chunks and checksums validate. Test quota and
  performance impact before deciding; do not store whole media files in one
  document.
- **Workers KV — secondary candidate.** It is included in Workers Free with
  1 GB storage, 100,000 reads/day, 1,000 writes/deletes/list operations/day,
  and a 25 MiB value limit. Requests exceeding Free quotas fail. 50 MiB assets
  require chunking, and KV is eventually consistent. The existing account's
  plan and no-payment requirement for creating a namespace are unverified;
  do not create a namespace until this is explicitly confirmed and approved.
- **Supabase Storage — unverified.** Supabase advertises a Free plan with
  private bucket/RLS and Firebase third-party auth support. Its reviewed
  official pages do not confirm that provisioning requires no payment method;
  free projects may pause after a week of inactivity. Do not create a project
  until no-card eligibility is confirmed.
- **Cloudinary Free — not accepted yet.** The Free plan is advertised as no
  credit card, but pricing lists Authentication Options on Advanced. A Worker
  proxy cannot make still-public Cloudinary objects private. Verify the
  account's Free entitlement for private/authenticated delivery before
  considering it; signed URLs are shareable bearer links.
- **Firebase Cloud Storage — excluded.** Firebase now requires Blaze to access
  or provision Storage buckets, so it violates the no-billing requirement.
- Client-side encryption can be an additional layer but is not private storage
  by itself; public ciphertext is still downloadable, and copied keys/plaintext
  cannot be revoked.

No private-media provider is integrated in Flutter. The app still uploads and
renders Cloudinary URLs. Keep Build 7 blocked; no public URL is an acceptable
fallback. See [Firestore quotas](https://firebase.google.com/docs/firestore/quotas),
[Firestore data types](https://firebase.google.com/docs/firestore/manage-data/data-types),
[Workers KV pricing](https://developers.cloudflare.com/kv/platform/pricing/),
[Workers KV limits](https://developers.cloudflare.com/kv/platform/limits/),
[Supabase Storage access control](https://supabase.com/docs/guides/storage/security/access-control),
and [Firebase Storage billing requirements](https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024).

## Firestore rules and deployment

No Firestore rules changes are required for the Worker: the existing rules deny
client notification creation and restrict reads/read markers to the owner. The
service account writes notification records through the Firestore REST API,
which is authenticated by Google OAuth and intentionally bypasses client Rules.
Do not loosen rules to make Worker writes possible.

No Worker, Firebase Rules, Cloud Functions, or APK was deployed or published.
