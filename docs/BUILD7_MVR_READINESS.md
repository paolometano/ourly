# Build 7 Minimum Viable Release readiness

**Assessment date:** 2026-10-25
**Current version:** `2.0.1+6`
**Target after approval:** `2.0.2+7`
**Decision:** **Not ready for final Android acceptance testing in this
environment.** No confirmed code defect was established by the checks that
could run, but Flutter validation and real-device behavior remain unverified.

## Release gates

1. **Flutter checks and app launch are unverified.** The Flutter SDK is not
   available on PATH or in the checked SDK locations. `flutter analyze` and
   `flutter test` could not run; no debug build or Android app launch was
   verified. `adb` is also unavailable here. This prevents a conclusion about
   compilation, crashes, or end-to-end behavior on Android.
2. **Live notification delivery is unverified.** The app calls the Cloudflare
   `/deliver` Worker for push delivery; its local tests pass, but the deployed
   Worker, service-account configuration, and real FCM delivery were not
   verified. Scheduled plan reminders use Cloud Functions/Scheduler; existing
   deployment notes report a prior billing/Blaze setup gate. Under the
   no-paid-services restriction, verify an already-approved push Worker in
   private testing and defer scheduled reminders unless an already-approved,
   no-cost backend is available. Do not enable billing or deploy without
   approval.

These are validation/configuration gates, not confirmed application defects.
No other critical code-only release blocker was confirmed in this review.

## Minimum viable security and media scope

- Firebase Authentication, email/password and Google Sign-In, pairing, App
  Lock, authenticated chat, and couple membership checks remain in scope.
- The active Firestore Rules require authentication and current membership for
  shared couple content. User documents and notification records are owner
  scoped; location writes are member-owned. Local emulator checks passed for
  chat, Couple Activities, Watch Together, and notification ownership.
- Cloudinary Free remains the media service. Existing and new Cloudinary
  delivery URLs are **public**: anyone who obtains a URL can view the asset.
  Firestore membership protects media references and app operations, but does
  not make a Cloudinary URL private. The app does not provide private media or
  end-to-end encryption.
- The Cloudinary API secret and Google service-account private key are read from
  Worker environment bindings, not embedded in the Flutter source. Firebase
  ID tokens gate Worker requests, and notification tokens are stored in
  owner-scoped user documents. Local tests do not verify deployed secret
  configuration.
- Basic client upload size/response validation is present. Advanced trusted
  uploads, checksum workers, integrity mechanisms, automated orphan cleanup,
  abuse prevention, and E2EE are not release requirements.
- No media was migrated or deleted. No R2, paid Firebase Storage, production
  deployment, version change, APK build, commit, or push was performed.

## Checks completed

| Area | Result |
| --- | --- |
| Cloud Functions unit tests | Passed: 7 tests |
| Firestore Rules emulator: chat | Passed, including couple-scoped media metadata, reactions, and pins |
| Firestore Rules emulator: Couple Activities | Passed, including member/form validation and former-member denial |
| Firestore Rules emulator: Watch Together | Passed, including outsider denial and schema/cooldown checks |
| Firestore Rules emulator: UI/notifications | Passed, including notification owner isolation and read-marker limits |
| Cloudflare Worker unit tests | Passed: 33 tests, including authenticated/current-member notification delivery and duplicate suppression |
| Flutter analyze / Flutter tests | Not run: Flutter SDK unavailable |
| Android build / device smoke test | Not run: Flutter SDK and `adb` unavailable |
| Production Auth, Worker push delivery, and backend configuration | Not verified; no production changes made |

The emulator and unit-test results establish only local behavior; they do not
verify Firebase production configuration, Google Sign-In setup, Cloudinary
account behavior, or actual device lifecycle/crash behavior.

## Concise two-device Android acceptance checklist

1. Install the approved candidate on both Android devices. Sign in with email
   and Google; verify sign-out, restart, and account recovery.
2. Create a shared space on one account and join with the other. Verify invalid,
   expired, reused, and outsider pairing attempts are denied.
3. Exchange chat text, photo, video, voice note, and location; test reply,
   reaction, pin, read state, and offline/reconnect behavior.
4. Create/edit/delete notes, plans, and memories; verify partner sync and
   notification preferences. Test push/reminders only if the backend is already
   available without enabling paid services.
5. Confirm Cloudinary images/videos load, and that product copy does not call
   their URLs private. Do not share sensitive media under an assumption of
   access control.
6. Exercise Android location rationale, "Allow all the time", explicit
   Share 24/7 consent, the ongoing foreground-service notification, deny/revoke,
   explicit stop, sign-out, and reconnect. Confirm sharing stops when consent
   or permission is withdrawn.
7. Exercise App Lock, background/foreground, process restart, and notification
   tap behavior; capture any crash logs on both devices.
8. Join the same Watch Together room, test playback controls/reactions, then
   verify membership removal ends shared access.

**Next release decision:** after analyzer/tests pass and the two-device checklist
is completed, review only any critical failures before requesting approval for
the version change and release artifacts.
