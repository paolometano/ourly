# Maps, profiles, and functional controls

The existing Ourly screen layouts, rounded cards, pink accents, Google login
image, and centered notices are retained. Light remains the default theme.

## What now works

| Control | Behavior |
| --- | --- |
| Home map icon / chat location action | Opens the live map. Each account explicitly starts its own foreground sharing. |
| Share my location | Requests device permission, publishes a fresh GPS fix at most every ten seconds, and shows the two partners' current pins. |
| Stop sharing / leave map / switch apps | Stops location collection; a successful server write removes coordinates from that user's current-location record. |
| Map target | Fits the currently shared positions. App/location settings buttons open the corresponding device settings when supported. |
| Profile avatars | Use the logged-in account's saved or Google photo, with an initials/icon fallback. Partner avatars use a separate couple-scoped display profile. |
| Edit Profile | Saves a display name and optional photo, phone number, and HTTPS video-call link. The form identifies which contact fields are shared with the partner. |
| Phone / video call | Opens the system phone dialer using the partner's shared number, or the partner's saved video-call link. With no video link, opens Google Meet's new-call page. |
| Chat + / image | Picks and uploads a photo or video, or opens voice recording/location sharing. |
| Chat emoji | Inserts the selected emoji at the current selection. |
| Chat microphone | Opens a foreground recorder with explicit Start, Stop & send, and Cancel actions. Recordings are limited to two minutes and stop when the app loses focus. |
| Chat menu | Opens the partner's shared profile, the map, or copies the current invitation code. |
| Join my partner | Redeems a valid, single-use invitation through the authenticated backend. Non-members cannot read couple metadata or add themselves directly. |
| Media messages | Photos open a zoomable viewer; voice notes play/pause; videos open a player with scrubbing, play/pause, and mute. |
| Memories Photos / Videos / All | Filters actual saved media. Add/edit accepts photos and videos. Long-press a memory to edit it. |
| Notification switches | Persist per account on the device and sync to the private user document. The server and receiver honor the corresponding category and message-preview choices. |
| Plan reminders | Store a reminder instant fifteen minutes before the selected time. Date-only plans use 9 AM; the form states this default. Class reminders have their own switch. |
| Theme | Light, Dark, and System, persisted across restarts. |
| App Language | English or Filipino UI labels. User-authored messages, titles, and notes are preserved verbatim. |
| Remember me | Persists the choice. Turning it off signs the account out at the next cold start. |
| Connected Account | Shows the current account/provider and offers email verification when applicable. |
| Export Data | Opens the system share/save sheet with a JSON export of the account and shared content. Media URLs are included; binary media, push tokens, live coordinates, and partner contact records are excluded. |
| Delete Account | Requires confirmation and password/Google reauthentication, then calls the trusted deletion function. It removes the account's private/shared profiles and location, rotates the remaining partner's invitation code, and preserves their shared content. A space with no remaining member is removed. |

The memory privacy switch is a fixed indicator: memories remain private to
the couple. It does not publish private content externally.

## Activate the Firebase backend

Local app changes do not publish Firebase rules or Functions. Review the
prepared files before deploying to the live `ourly-fefb7` project:

The approved deployment was attempted on October 20, 2026. Firebase compiled
the rules but stopped before releasing changes because the project needs the
Blaze plan to enable Cloud Build/Functions. Billing was not changed. Once the
project owner enables the required plan, retry the deployment command below.
Deployment is currently left pending at the owner's request.

Install the updated app when rolling out these rules. Older builds that redeem
invitations by writing membership directly need this new callable join flow.

- `firestore.rules`: owner-only location writes, member-only location/profile
  reads, strict shared profile/media schemas, existing private user isolation.
- `firestore.indexes.json`: the collection-group reminder index.
- `functions/index.js`: authenticated invite redemption, partner notification dispatch, the reminder scheduler,
  and recently reauthenticated account deletion, deployed in `asia-southeast1`.

Cloud Functions/Scheduler require the project's applicable billing and API
configuration. No billing settings are changed by this implementation.

```powershell
npm.cmd --prefix functions ci
firebase deploy --only firestore:rules,firestore:indexes,functions:ourly --project ourly-fefb7
```

Before deployment, map/shared partner-profile writes will be denied by the
old rules, the invite/deletion callables are unavailable, and automatic notifications
and reminders will not run. The app reports these errors in its UI.

The existing Cloudinary unsigned preset `ourly_memories` must accept the image,
video, and audio formats used by the pickers/recorder. Video and audio use
Cloudinary's `video` resource endpoint. The client enforces 10 MB for photos
and 50 MB for video/audio. No Cloudinary account configuration or production
uploads are performed during development. Cloudinary asset deletion is not
included in account cleanup; shared media references may remain with a partner.

## Location privacy and device verification

Only while-in-use location permissions are requested. No background location
permission, service, or route history is added. Pins expire from the map after
90 seconds without a fresh capture and server timestamp. Expiry hides a pin;
it is not server-side deletion. Abrupt process termination or loss of
connectivity can leave the last coordinate stored until a successful stop,
replacement, or account cleanup.

On two paired Android accounts, verify explicit permission consent, approximate
location, movement, Stop, back navigation, switching apps, screen lock, disabled
GPS, denied/permanently denied permissions, and offline recovery. Verify external
phone/video handoffs, microphone permissions, attachment uploads/playback, and
push/reminder delivery after backend deployment. Automated tests do not obtain
or share a user's real device location.

## Reproduce local checks

Verified on October 20, 2026: Dart analysis reported no issues; all 20 Flutter
tests, four backend policy tests, Firestore compatibility/access checks, and five
invite/account-cleanup integration groups passed. The final Android debug APK
also built successfully at `build/app/outputs/flutter-apk/app-debug.apk`.

```powershell
flutter analyze
flutter test
npm.cmd --prefix functions test
npm.cmd --prefix functions run check
firebase emulators:exec --only firestore --project demo-ourly-ui "node tools/check_firestore_ui.mjs"
firebase emulators:exec --only firestore,auth --project demo-ourly-ui "node functions/test/account_cleanup_emulator.cjs"
flutter build apk --debug
```

The emulator checks only the disposable `demo-ourly-ui` project. The test script
refuses to run without a local `FIRESTORE_EMULATOR_HOST`.

Implementation references: [Flutter Map](https://docs.fleaflet.dev/),
[Geolocator](https://pub.dev/packages/geolocator),
[Record](https://pub.dev/packages/record),
[Share Plus](https://pub.dev/packages/share_plus),
[Firebase callable Functions](https://firebase.google.com/docs/functions/callable),
[scheduled Functions](https://firebase.google.com/docs/functions/schedule-functions),
and [FCM Android priority](https://firebase.google.com/docs/cloud-messaging/android-message-priority).
