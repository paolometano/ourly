# Ourly 1.0.3+4 — free-plan fixes

The app keeps Firebase project `ourly-fefb7` on Spark. No billing upgrade is
needed for the anniversary editor, foreground activity alerts, or account
deletion. The Firestore rules in this workspace must be deployed with this APK.

## Behavior

- Edit Profile contains **Relationship Start Date**. It saves only
  `couples/{id}.relationshipStartDate`, as a timestamp for midnight in Manila.
  The profile listens to the shared document on both accounts. Days Together
  counts Manila calendar dates and refreshes at midnight or app resume.
- A missing anniversary prompts the user to choose one; account creation is
  not treated as an anniversary. No date/year is assumed or migrated.
- Foreground alerts listen for new partner messages, plans, notes, and memories.
  Category preferences and hidden previews apply. Push and foreground events
  share IDs to avoid duplicate alerts. Android notification permission is
  required. The notification icon is retained in optimized builds.
- FCM token registration uses registration tokens, matching the existing Admin
  SDK sender. The previous installation IDs are not compatible with that sender.
- Account deletion asks for password/Google confirmation, stops notification
  writes, atomically deletes the private profile, shared contact/location, and
  couple membership, then deletes the Firebase Auth account. A remaining
  partner keeps shared content and receives a rotated invitation. The rules
  require recent sign-in and reject partner removal or unrelated metadata edits.
  If Auth deletion fails after Firestore cleanup, the notice tells the user to
  retry; the cleanup is safe to repeat. Settings remain available from pairing.
- An empty couple's shared content remains inaccessible after its final member
  leaves. This client flow does not recursively purge historical shared media.
- Memory and chat photo viewers fill the viewport, center the image, preserve
  aspect ratio, and allow pinch zoom.
- Startup uses the existing first-frame loading/retry screen. Native errors are
  logged instead of displaying technical exception text as the entire app.
  Existing R8 keep rules for SharedPreferences JNI remain enabled.

## Validation and deployment

```powershell
flutter analyze
flutter test
node --test functions/test/notification_policy.test.js
$env:JAVA_HOME = 'D:/androidjdk/jbr'
$env:PATH = "$env:JAVA_HOME/bin;$env:PATH"
firebase.cmd emulators:exec --only firestore --project demo-ourly-ui 'node tools/check_firestore_ui.mjs'
firebase.cmd deploy --only firestore:rules --project ourly-fefb7
flutter build apk --release
```

The emulator checks cover both partners' anniversary edits; outsider, future,
invalid, and membership-changing edits; atomic owner deletion; recent sign-in;
partner/outsider deletion rejection; retained partner content; invitation
rotation; retries; unpaired accounts; and last-member deletion with absent
contact/invitation documents.

Initial checks ran without a connected Android device. Once the phone was
connected, its release logs reproduced a missing Kotlin JNI class; see
`STARTUP_FIX.md` for the additional 1.0.3+4 keep rules and the artifact check.
Cold-launch verification of that corrected APK is pending. Real partner push
delivery and Google reauthentication still require device testing. Install the
APK over the existing app with the same signing key; do not uninstall or clear
app data.

## Free-plan limits

The live project has no deployed Cloud Functions. Firebase rejected function
deployment because enabling Cloud Build requires Blaze. Closed-app push,
scheduled server reminders, and the pre-existing invitation-joining callable
remain unavailable without a trusted backend. Foreground alerts and the new
account deletion flow do not depend on those functions.

After explicit approval, `firestore.rules` was compiled and deployed successfully
to `ourly-fefb7` on October 21, 2026. Tests ran only against disposable emulator
accounts; no real account was deleted. The project remains on Spark.
