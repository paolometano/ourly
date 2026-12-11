# Ourly shared features upgrade

> Historical instructions for the earlier Supabase implementation, not the
> current Firebase Build 7 architecture. The private Supabase photo-storage
> statements below do not describe current media access: Cloudinary delivery
> URLs in the current app are public. See
> [Build 7 MVR readiness](BUILD7_MVR_READINESS.md).

## Install the source

1. Back up your existing project folder. Copy this archive's contents into your
   existing `our_app` project. Replace files when asked. Keep your existing
   platform folders and release signing files.
2. Run the commands below from the project folder in VS Code's terminal:

   ```powershell
   flutter pub get
   flutter analyze
   flutter test
   flutter build apk --release
   ```

3. Install `build/app/outputs/flutter-apk/app-release.apk` over the existing app.
   Keep the same signing key. Do not uninstall or clear app data: your existing
   encrypted chat private key belongs to the original installation.

The archive omits generated caches and machine-specific `android/local.properties`.
Flutter regenerates local properties. It includes the original launcher icon.
The ZIP did not contain the separate source icon asset, so that asset was restored
from its largest existing launcher PNG. The SDK and dependency constraints already
in your project remain in place; added dependencies are in `pubspec.yaml`.

## Database update (required for the new tabs and alerts)

In Supabase's SQL editor, run:

`supabase/migrations/202610170003_shared_features.sql`

This extends your existing database, after the existing `202610170002` setup
migration. It does not create a new Supabase project or replace your pairing data.
It adds private photo storage, content functions, partner notification triggers,
notification inbox tables, push tokens, and Realtime publication entries.

The ZIP contained an adapter migration, not the original table-creation SQL.
The new migration targets the columns already used by that adapter and chat code:
UUID IDs and couple IDs, `notes.author_id/message`, `memories.author_id/caption/
memory_date`, `plans.created_by/title/details/plan_at/completed`, and
`messages.sender_id`. If the SQL editor reports a missing column or table, the
transaction rolls back. Run `supabase/inspect_schema.sql` and use the results to
reconcile the original schema before retrying. Do not apply the old SQL draft
in `supabase/drafts`.

Existing chat tables and their access policies are preserved. Realtime SELECT
policies for the existing content/chat tables still govern live refresh. Pull to
refresh and returning to the app also reload content through membership-checked
RPCs. Read receipts/reactions require the existing Realtime setup for those tables.

## What works after the database update

- Notes: create, read, edit, and delete your own notes.
- Memories: captions, dates, and an optional JPEG, PNG, or WebP image. Photos are
  resized by the Android picker to at most 1920 pixels with JPEG quality 82 where
  supported, then checked against an 8 MiB upload limit. Tap a photo to zoom.
- Plans: title, details, local date/time, editing, deletion, and a completed toggle.
  Either partner can mark a plan completed. Only the creator edits/deletes it.
- Notifications: an inbox and unread badge for new messages, notes, plans, and
  memories from your partner. Tap an alert to open its tab. Own additions do not
  generate partner alerts for yourself. Editing does not send another add alert.
- Chat: retained draft/scroll on tab switches, date separators, send progress,
  gentle new-message animation, reduced-motion support, and a latest-message
  button. Reading older messages does not force a scroll to the bottom. Only
  decrypted messages overlapping the active chat viewport get read receipts.

Shared content loads 30 records per page. Chat preserves its existing newest-100
message limit and original encryption/key format. Notes, plans, and photos use
private authenticated Supabase access; they are not end-to-end encrypted chat.

## Android notifications while the app is closed

The new client and server code are included, but your private Firebase setup is
not present in the supplied ZIP. Without these steps, in-app notifications still
work. Closed-app notifications require all of the following:

1. Create or open a Firebase project. Register the existing Android application
   ID `com.example.our_app`. Download `google-services.json` and place it in
   `android/app/google-services.json`. The Gradle Google Services plugin activates
   only when that file exists. No Dart Firebase options file is needed for this
   Android-only configuration.
2. Enable the Firebase Cloud Messaging API. Generate a service-account key from
   Firebase Project settings > Service accounts. Keep the JSON on your computer
   and in Supabase Edge Function secrets, never inside the Flutter source/assets.
3. Set two Supabase Edge Function secrets:
   - `FCM_SERVICE_ACCOUNT_JSON`: the complete service-account JSON serialized on
     one line. Its Firebase project must match `google-services.json`.
   - `OURLY_PUSH_WEBHOOK_SECRET`: a long random secret, used only by the database
     webhook and Edge Function.
4. Deploy the supplied Edge Function using your connected Supabase CLI project:

   ```powershell
   supabase functions deploy notify-partner --no-verify-jwt
   ```

   The function authenticates its webhook with `x-ourly-hook-secret`. The JWT
   gateway is disabled only for this secret-protected function.
5. In Supabase Database Webhooks, create an INSERT webhook on
   `public.ourly_notifications`. Point it to:
   `https://YOUR_PROJECT_REF.supabase.co/functions/v1/notify-partner`

   Add `Content-Type: application/json` and
   `x-ourly-hook-secret: YOUR_OURLY_PUSH_WEBHOOK_SECRET` as headers. Use the normal
   Supabase webhook JSON payload (type/schema/table/record).
6. Rebuild/install the APK on both phones. Open Ourly, tap the bell, tap
   **Enable alerts**, and allow Android notification permission. Sign into the
   account used on that phone and complete pairing. Both devices need Google Play
   services and an internet connection for FCM delivery.
7. Put one phone's app in the background. On the other phone, send a message,
   add a note, and add a plan. Confirm one alert for each and tap each to open
   the appropriate tab. Repeat with the app swiped away. Android force-stop is
   different: reopen the app after using Force stop in Settings.

Notification text is generic. The push server never reads/decrypts chat content,
photo captions, or plan details. The inbox is the durable record. System push is
best effort and may arrive later with network/battery restrictions. A delivery
ledger skips already-successful devices on webhook retry; Android uses the
notification ID as its tag. Concurrent retries can still refresh the same alert.

Check Edge Function logs and Database Webhook HTTP responses if alerts do not
arrive. Configure webhook retries/monitoring for failed deliveries. A failed event
can be retried by POSTing the same original webhook body with the secret header.
Events already read or successfully pushed are skipped. An event created before
a phone registers stays in the inbox; registration does not replay old alerts.

This release notifies on added plans. It does not schedule a reminder before the
plan's date/time. Existing sign-in, pairing, update checks, and chat keys remain.

## Checks

See `VALIDATION.md` for the checks run on this delivery. Additional local checks:

```powershell
flutter analyze
flutter test
npm install --prefix tools
npm test --prefix tools
```

The database tests run against an isolated PostgreSQL-compatible database fixture.
They do not connect to or change your live Supabase project.
