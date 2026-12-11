# Delivery validation

> Historical record from the earlier Supabase implementation. Its “private
> photo access” checks do not describe the current Firebase/Cloudinary app.
> Current Cloudinary delivery URLs are public; see
> [Build 7 MVR readiness](BUILD7_MVR_READINESS.md).

Checked on 18 October 2026.

## Passed

- Dart formatter parsed all 50 Dart source/test files successfully.
- `flutter test --no-pub`: all 94 tests passed on the installed Windows Flutter SDK.
- `flutter analyze --no-pub`: no issues found on the final source.
- The earlier delivery recorded `npm test --prefix tools` passing against an
  isolated PGlite PostgreSQL fixture. This pass did not rerun it: Node/npm is
  unavailable in the current shell.
- The SQL checks cover applying and rerunning the migration, content CRUD,
  idempotent saves, couple isolation, author-only edits/deletes, shared plan
  completion, private photo access, recipient-only notifications, message
  notification triggers, and membership-protected summary counts.

The fixture models the columns used by the supplied project. This is not a
verification of your live Supabase database or its original policies.

## Not verified in this environment

Android release compilation is in progress. Device UI checks and live backend
flows have not been verified. The existing dependency cache and lockfile were
used for the Flutter checks; dependencies were not upgraded.

Deno type checking could not fetch its npm dependencies because the registry
connection was refused. The Edge Function has not been deployed or tested with
live Firebase credentials. Background push needs the setup in UPGRADE.md.

## Required checks before releasing

Run `flutter pub get`, `flutter analyze`, `flutter test`, and
`flutter build apk --release` on your development computer. Run
`deno check supabase/functions/notify-partner/index.ts` with registry access.
Apply the SQL migration to your existing Supabase schema. Test registration,
email confirmation, startup retry, pairing, content creation/editing, photo
uploads, and chat on two accounts/devices. Confirm foreground and background
notifications after Firebase setup. Test denied notification permission,
offline saves/retries, tab switching, and long message scrolling.

The Android build still uses the existing debug signing key. Configure a
production signing key before store distribution. Firebase Android configuration
is absent, so background push requires the setup in `UPGRADE.md`. Password
recovery requires a real recovery page and `PUBLIC_APP_URL`; without that URL,
the app explains that recovery is not configured instead of emailing a dead link.
