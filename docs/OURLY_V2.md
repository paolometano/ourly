# Ourly V2 implementation and validation

This upgrade modifies the existing Firebase Flutter app. The checkpoint branch
`checkpoint/ourly-v2-before-upgrade` points to `8e6d92f`. No production data,
security rules, functions, notification settings, or accounts were changed by
deployment or testing. No new project or conversation database was introduced.
Phase 2B adds `connectivity_plus` for local offline-queue retry signaling.

## Implemented behavior

- Chat opens to the couple's single conversation inbox: live partner name/photo,
  latest text/photo/voice/video preview, date/time, sent indicator and unread dot.
  Empty, loading and error states are included. The latest-message query reads
  one message. Old messages remain in their existing collection.
- Right swipe or long-press → Reply selects a compact quote. The composer shows
  the sender and preview, supports cancellation, and sends the quote with text
  or media. Quote taps scroll through loaded history to the original message;
  unavailable or unloaded originals show a notice. Load older history first
  when the original is outside the loaded pages.
- Long-press opens rounded actions near the message with ❤️ 😂 😮 😢 👍,
  Reply and Remove my reaction. Re-selecting a reaction removes it. Badges
  update live for sent/received messages, including older loaded pages.
- Removed video calling from the header, its launch handler and Profile's video
  meeting-link editor. Phone dialing, video attachments, audio recording,
  voice playback, photos and other media stay available. `video_player` remains
  necessary for attachments and memories. Legacy `videoCallUrl` storage remains
  compatible with the existing shared-profile schema; it has no launch UI.
- Chat history initially loads 40 documents with a timestamp/document-ID cursor.
  Its live newest segment has a fixed oldest boundary; new arrivals cannot
  push documents out and create pagination gaps. Each older page has a live
  listener and contains up to 40 messages. The newest segment grows during the
  session; returning to chat retains the draft and loaded history. Listeners,
  scroll and text controllers are released with the screen. Rendering is lazy.
- Read cursors advance only when the conversation is active, near the newest
  messages and the app is foregrounded. Resume and returning to chat retry the
  read update. Reads never use pending local timestamps. Unread tracking uses
  a dot rather than downloading messages to calculate a count.
- Notifications retain `ourly_partner`, Android permission requests, token
  registration/refresh and logout cleanup. Own actions are filtered. Live
  listener setup has a generation guard to prevent concurrent duplicate
  subscriptions. FCM and live fallback events share event IDs, stable Android
  notification IDs, `onlyAlertOnce`, and a bounded per-account persisted recent
  event list. The backend uses the sender's shared display name. Tap routing
  checks the recipient and couple before selecting chat/notes/plans/memories,
  including launch from a local notification or FCM notification.
- Paired couples without a confirmed date see “When did your story begin?”
  before entering their shared space. A date must be selected explicitly;
  creating an account or couple does not assign an anniversary. A solo creator
  retains access to their invitation/shared space until the partner joins.
- Existing dates without `anniversaryConfirmed: true` require confirmation.
  No silent migration assumes they were correct. Existing confirmed dates remain
  intact. Profile → Edit Profile → Relationship Start Date opens a separate
  editor, which saves only anniversary fields and preserves unsaved profile
  input. Concurrent partner edits require reloading before saving.
- Days Together uses the confirmed shared date and Asia/Manila calendar days.
  It refreshes at Manila midnight and on resume. Missing confirmation shows
  “Set date”. The requested 2025-10-02 → 2026-10-21 example produces 384.

## Phase 2A chat additions

- Long-press reactions remain one emoji per authenticated UID; badges group
  counts, and reactions are permitted only on the caller's UID key by Rules.
- Pins are stored at `couples/{cid}/pins/{messageId}` with server `pinnedAt`
  and authenticated `pinnedBy`. The client prevents duplicates by using the
  original message ID, limits its pin view to 50, allows either partner to
  remove a pin, and reports stale message references without breaking the
  conversation.
- Conversation search scans at most the latest 500 messages and highlights
  case-insensitive text matches. Shared media scans at most the latest 150
  messages and groups Cloudinary photo, video and audio attachments without
  uploading or deleting files.
- The inbox reports `Sending`, `Sent`, `Seen`, and locally observable `Failed`
  states. It does not report `Delivered`: FCM acceptance is not proof that a
  recipient device received the message, and there is no safe recipient
  acknowledgment in the existing backend.
- New message/pin queries use only single-field ordering and limits. No new
  composite index is required. The pin limit is enforced by the client; Rules
  enforce couple membership and pin validity but cannot atomically count
  documents in a subcollection.

## Files

Created:

- `lib/services/ourly_chat.dart`: preview, reply snapshot and unread logic.
- `lib/widgets/ourly_chat_inbox.dart`: inbox, as a private Dart part of the app.
- `lib/widgets/ourly_anniversary_setup.dart`: setup and separate date editor.
- `test/ourly_chat_test.dart`: compatibility, previews, unread and reply tests.
- `docs/OURLY_V2.md`: this handoff.

Modified:

- `lib/ourly_firebase_app.dart`: pairing gate, inbox navigation, chat actions,
  history pagination, read tracking, invitation expiry display and notification
  navigation.
- `lib/services/ourly_account.dart`: secure Firestore invitation creation,
  joining, legacy-code rotation and account departure.
- `lib/services/ourly_notifications.dart`: deduplication, sender checks,
  listener setup race and notification launch routing.
- `lib/services/ourly_relationship.dart`: confirmation and transactional saves.
- `lib/widgets/ourly_days_together.dart`: missing-date prompt.
- `lib/widgets/ourly_profile_editor.dart`: separate anniversary editor and
  removal of meeting-link UI.
- `functions/index.js`: sender display name and recipient/couple routing data;
  removed the obsolete `joinOurlyCouple` callable.
- `firestore.rules`: replies, own reactions, own read cursors and confirmed
  anniversary updates, plus atomic invitation creation, consumption, rotation
  and account departure.
- `test/ourly_notifications_test.dart`, `test/ourly_relationship_test.dart`:
  notification and calendar regression coverage.
- `tools/check_firestore_ui.mjs`: V2 rules checks, pairing attack cases,
  concurrent invitation consumption, and account-deletion compatibility.
- `README.md`: current implementation notice and this handoff link.

Removed files: none. No changes to `main.dart`, Firebase initialization,
SharedPreferences startup compatibility, Android build/signing/R8 configuration,
live location permissions, dependency constraints, or update detection.

## Phase 2A files and verification

Phase 2A touched `lib/ourly_firebase_app.dart`,
`lib/services/ourly_chat.dart`, `lib/widgets/ourly_chat_inbox.dart`,
`firestore.rules`, `test/ourly_chat_test.dart`, and the new
`tools/test_chat_rules.mjs`. The existing uncommitted App Lock service and test
were also completed narrowly so the pre-existing Google external-auth calls
compile and avoid relocking during an active sign-in.

Validation for this phase: `flutter pub get` succeeded, `flutter analyze`
reported no issues, all 84 Flutter tests passed, the existing Firestore
emulator regression script passed 168 checks, the chat Rules emulator script
passed 13 checks, the notification-policy suite passed 7 tests, and the
Cloudflare notification Worker suite passed 10 tests. Rules tests use disposable
demo project IDs; no production data or backend deployments were touched.

## Phase 2B chat experience

- The inset rounded composer keeps reply previews and send feedback, adds
  direct camera/gallery/emoji/voice actions, and expands with longer text.
- Voice recording shows a bounded live amplitude waveform and timer, supports
  swipe-left cancellation or a lock, and offers a local preview before send.
  Voice bubbles provide seeking, progress, and 1x/1.5x/2x playback. The compact
  bubble waveform is a progress visualization, not an extracted audio spectrum.
- Chat color, wallpaper, dim/blur, and font preferences are per-user and
  per-conversation on-device settings. Selected wallpaper images are copied to
  private app storage and are not uploaded. Crop-to-fill uses `BoxFit.cover`.
- Emoji recents and favorites are local per-user settings. The sticker tray
  uses supported emoji glyphs rather than downloaded or uploaded image assets.
- Text messages composed offline are stored in `FlutterSecureStorage` in a
  queue scoped to the authenticated UID and couple ID. Stable Firestore document
  IDs prevent duplicate messages on retry. A transaction rechecks the current
  couple membership before writing queued messages, and the queue entry is
  removed only after Firestore confirms the write. Offline entries are shown as
  waiting/sending; rejected writes can be retried or discarded. Attachments and
  voice recordings are not part of this text-only queue.
- No Firestore schema or Rules changes are required for Phase 2B. No backend
  deployment or production-data migration was performed.

## Firestore schema and security

The existing default Standard edition database and `couples/{cid}` remain in use.

| Path | Optional new fields / meaning |
| --- | --- |
| `couples/{cid}/messages/{id}` | `reply: {messageId, senderId, senderName, type, preview}`; snapshot capped at 160 Unicode scalars; no copied media URL |
| Same message | `reactions: {uid: emoji}`; at most one active reaction per user |
| `couples/{cid}/reads/{uid}` | `messageId`, `readAt` (original message timestamp), `updatedAt` (server timestamp) |
| `couples/{cid}/pins/{messageId}` | `messageId`, `pinnedBy` (Auth UID), `pinnedAt` (server timestamp); create only for an existing message, delete by either member |
| `couples/{cid}` | `anniversaryConfirmed: true`, `anniversaryUpdatedAt` (server timestamp), `anniversaryUpdatedBy` (authenticated UID) |
| Same couple | Existing `relationshipStartDate` remains a Firestore Timestamp representing Manila midnight; no format conversion or duplicate couple |
| `couples/{cid}` | `inviteCode` (12 random characters), `inviteExpiresAt` (24-hour lifetime), and the existing `memberIds` |
| `invites/{code}` | `coupleId`, `createdBy`, server `createdAt`, and `expiresAt`; invitation records are single-use |

Old messages without the optional fields render as before. Reactions are
transactional map updates; Rules permit changes only to the caller's UID key
and never permit editing message content/sender/time. Maps are bounded at 100
UIDs so retained reactions from departed members do not prevent re-paired members
from reacting; former members cannot access the couple or alter their old
reaction. Reply metadata is bounded,
has an allowlist and must reference a message in the same couple with the
original sender/type. A read cursor must belong to the caller, reference a real
message/time and never move backward. Only paired members may save a confirmed,
nonfuture Manila-midnight anniversary, with the caller as updater. The client
transaction compares the originally displayed date, confirmation and revision
before saving, including after retries. `users/{uid}` remains owner-only, so
email and FCM tokens are never exposed through partner profiles.

Pair creation, joining, invite rotation and membership linking now use client
Firestore writes on the Spark plan; pairing no longer calls Cloud Functions.
The rules require the couple/user/invite writes to match as one atomic batch or
transaction. Only current couple members can read the couple document, including
anniversary fields. Unpaired invitees can read an active invitation when they
know its high-entropy code, but cannot read the couple document before joining.
Codes are generated with `Random.secure()`, expire after 24 hours, and are
consumed with the membership update. Existing eight-character invitations are
legacy and cannot be joined; the solo owner can rotate one by tapping the invite
sharing action. Rotation and the surviving partner's invite after account
departure are also emulator-tested.

Rules were compiled and exercised by the local Firestore emulator. Its
permission-denied logs are expected for negative tests. Checks include outsider
and signed-out reads, sender spoofing, malformed/oversized data, cross-member
reaction edits/removal, content mutation through reactions, forged read cursors,
anniversary actor spoofing, future dates, confirmation reset and the original
atomic account-deletion authorization workflow. Additional checks cover reactions
after account departure and re-pairing; invalid, expired, self, paired, replayed
and concurrent invitation joins; unauthorized membership writes; legacy invite
rotation; and anniversary privacy before pairing. No real accounts were deleted.

I've set up prototype Security Rules to keep the data in Firestore safe. They
are designed to be secure for couple membership, each user's reactions and read
cursors, confirmed anniversaries, and private notification tokens. However, you
should review and verify them before broadly sharing your app. If you'd like, I
can help you harden these rules.

No new composite index is required: chat uses `createdAt DESC, __name__ DESC`,
supported by the existing single-field descending index; previews use only
`createdAt DESC LIMIT 1`. Keep descending indexing enabled. Existing
`firestore.indexes.json` retains the collection-group `plans.remindAt ASC`
index used by the scheduled reminder backend.

## Firebase deployment (not executed)

Review and approve Rules before deployment. For an app rollout, deploy Rules
before distributing this APK: old Rules reject new replies/reactions/reads and
anniversary confirmation fields. Older APKs' date-only anniversary writes will
be rejected by the new confirmation requirement; coordinate the APK rollout.

From the project root, after review:

```powershell
firebase.cmd deploy --project ourly-fefb7 --only firestore:rules,firestore:indexes
```

Alternatively, copy the reviewed `firestore.rules` into Firebase Console →
Firestore Database → Rules and Publish. The existing collection-group reminder
index can be deployed using the CLI command above. No chat composite index is
needed in the Console.

The trusted sender already exists in `functions/index.js` as `notifyPartner`,
a v2 Firestore creation trigger in `asia-southeast1` for messages, plans, notes
and memories. It excludes the actor, honors recipient preferences/preview privacy,
sends high-priority data-only Android pushes and removes invalid tokens.
No FCM server secrets or service-account keys belong in the Flutter application.

Install/validate backend dependencies, then deploy only the reviewed sender:

```powershell
npm.cmd ci --prefix functions
npm.cmd test --prefix functions
npm.cmd run check --prefix functions
firebase.cmd deploy --project ourly-fefb7 --only functions:ourly:notifyPartner
```

Pairing does not require a Cloud Function or Blaze billing. The obsolete
`joinOurlyCouple` callable was removed from source; no Cloud Functions were
deployed. If that old callable had previously been deployed, removing it from
the deployed project requires a separately approved Functions deployment.

The existing `sendPlanReminders` scheduler and its index are needed only for
timed reminders; plan-creation alerts use `notifyPartner`. No need to redeploy
or replace the working account-deletion backend/client workflow.

Cloud Functions deployment requires the Blaze billing plan, even when usage
fits available no-cost quotas. The Firestore foreground fallback can show new
content while the app is active; it cannot provide terminated/background delivery
without a trusted push sender. See [Firebase function setup](https://firebase.google.com/docs/functions/get-started?platform=flutter).

Data-only FCM preserves account/settings checks in the background handler, but
delivery remains subject to Android/OEM battery policies. Force-stopping an app
in Android Settings prevents delivery until it is reopened. See [FCM Flutter
receiving guidance](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages).
Persisted deduplication plus stable IDs mitigate retried delivery across isolates;
there is no claim of exactly-once transport. No two-device delivery validation
or deployed-function verification was performed in this workspace.

## Automated validation

Environment: Flutter 3.47.7, Dart 3.13.5. Backend syntax/policy checks used the
installed Node runtime; the deployed backend runtime remains Node 22. Emulator
checks used the cached Firestore emulator with JDK 25 and disposable
`demo-ourly-ui` data.

The initial debug build was interrupted after memory contention with IDE
Gradle processes. Final build runs use a process-local limit, without editing
the project's Gradle or release configuration:

```powershell
$env:GRADLE_OPTS='-Dorg.gradle.jvmargs=-Xmx1536m -Dorg.gradle.workers.max=1 -Dkotlin.compiler.execution.strategy=in-process'
flutter build apk --debug
flutter build apk --release
```

Retained upstream warnings concern Kotlin Gradle Plugin compatibility with
future Flutter versions and deprecated/unchecked Java APIs. No dependency or
Android configuration migration was made as part of this feature upgrade.

These are validation APKs, with the existing version `1.0.3+4`. Before publishing
an update, increment both version name and code using the existing release
process so automatic update detection can distinguish the new release.

| Check | Result |
| --- | --- |
| `flutter pub get` | Passed; dependency constraints unchanged |
| `flutter analyze` | Passed with no issues (final run) |
| `flutter test` | 38 passed (final run), including persisted-event coverage |
| `node --test functions/test/notification_policy.test.js` | 4 passed |
| `node --check functions/index.js` | Passed |
| Firestore emulator `tools/check_firestore_ui.mjs` | 116 checks passed, including V2, retained reactions and existing free-plan deletion regression checks |
| `flutter build apk --debug` | Passed; `build/app/outputs/flutter-apk/app-debug.apk` |
| `flutter build apk --release` | Passed; `build/app/outputs/flutter-apk/app-release.apk` (61.8 MB as reported by Flutter) |

Final validation logs are in `build/ourly-v2-analysis.log`,
`build/ourly-v2-tests.log`, `build/ourly-v2-rules.log`,
`build/ourly-v2-debug.log`, and `build/ourly-v2-release.log` (local ignored build
artifacts). The final debug build took 749.9 seconds and the release build took
328.1 seconds on this machine. Both completed with exit code 0. The emulator
run against the final Rules also exited with code 0, including the retained
reaction checks added during final review.

To rerun security checks (local disposable database only):

```powershell
$env:JAVA_HOME='D:\androidjdk\jbr'
$env:PATH="$env:JAVA_HOME\bin;$env:PATH"
firebase.cmd emulators:exec --only firestore --project demo-ourly-ui "node tools/check_firestore_ui.mjs"
```

## Two-device Android checklist (unverified)

Use two disposable paired accounts and both build modes. Never delete real
accounts or existing shared content for testing.

- [ ] Clean startup and returning login; password login/registration, Google
  Sign-In, Remember Me, logout and FCM-token cleanup.
- [ ] Create an invite on A and join on B; no duplicate couple/conversation;
  setup appears for both only after pairing. Legacy unconfirmed dates require
  confirmation. A confirmed date survives restart.
- [ ] Pick a past/today anniversary and verify both devices agree; Profile edits
  synchronize; simultaneous edits report a conflict instead of overwriting.
  Check 384-day example, leap day, Manila midnight and resume across midnight.
- [ ] Inbox avatar/name, empty state, all media previews, timestamp, sent mark;
  unread dot appears on incoming messages and clears only when chat is active
  at the newest messages. Verify with the other device viewing older history.
- [ ] Send over 80 test messages, including equal timestamps; load older pages,
  receive a new message during pagination and verify no gaps or duplicates.
- [ ] Swipe and long-press Reply on sent/received text/photo/voice messages;
  cancel, send, inspect quoted name/preview, and jump to loaded originals.
  Verify notice for an original outside loaded history.
- [ ] Add/change/remove each reaction from both accounts concurrently; verify
  badges live on both devices and on loaded historical messages.
- [ ] Photo/video attachments, image viewing/zoom, voice recording/playback,
  notes, plans, memories and previews still work. Switch tabs while drafting
  text or a reply and verify the draft survives.
- [ ] On Android 13+, grant/deny notification permission. Verify category toggles
  and hidden previews, notification channel `ourly_partner`, sender names and
  message/media previews.
- [ ] From A create a message, note and plan while B is foregrounded,
  backgrounded, then normally terminated. Verify one notification, none to A,
  correct tap routing, cold launch and delayed/retried delivery behavior.
- [ ] Tap a stale notification after changing accounts; it must not open the
  previous account's conversation. Repeat notification tests with release APKs.
- [ ] Themes, language, partner profile edits, invite sharing and automatic APK
  update detection still work. Live location opt-in/permissions/map updates
  retain their existing behavior; no background location tracking was added.
- [ ] Inspect account-deletion confirmation/reauthentication without confirming
  on real accounts. Complete destructive flow only with disposable test accounts;
  emulator authorization/cleanup checks already cover the existing workflow.

Build success does not establish real Google Sign-In, microphone/media,
location or push delivery behavior. Those require the checklist above. Rules
deployment and backend availability are rollout blockers, not completed actions.
