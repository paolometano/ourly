# Release and deployment guide

Do the steps in order. Budget about 1-2 hours the first time.

## 0. Before you start - decisions that cannot be undone later
1. **Application ID.** It is currently `com.example.our_app`. Google Play **rejects**
   `com.example.*`. Changing it makes Android treat the app as a different app: users must
   reinstall and **lose their encrypted chat history** (private keys live in the app's storage).
   - Sharing the APK with a few people / existing installs: keep it and skip this.
   - Publishing on Google Play: choose the final ID now (e.g. `app.ourly.mobile`), before
     real users exist. Change it in `android/app/build.gradle.kts` (`namespace` and
     `applicationId`), move `MainActivity.kt` to the matching folder and `package` line,
     and register the same ID in Firebase.
2. **Signing key.** Lose it and you can never update the app. Back it up (section 3).

## 1. Prepare the Supabase database
1. **Backup** first: Dashboard > Database > Backups (Pro) or `supabase db dump`.
2. In **SQL Editor**, run in order (each is re-runnable):
   1. `supabase/migrations/202610170002_existing_couple_setup.sql`
   2. `supabase/migrations/202610170003_shared_features.sql`
   3. `supabase/migrations/202610180004_release_hardening.sql`
   If one reports a missing table/column it rolls back; run `supabase/inspect_schema.sql`,
   reconcile, retry. Prerequisites: `create_couple`/`join_couple` exist, and pgcrypto is
   enabled (Database > Extensions).
3. Run `supabase/audit_schema.sql`. Fix every row of query 2 (tables without RLS) and review
   queries 3, 6 and 7. Query 1 lists tables you may remove after a backup.
4. Set the update row (Table Editor > `app_config`, or SQL):
   `update public.app_config set latest_build=1, minimum_build=1, latest_version='1.0.0' where id=1;`

## 2. Supabase Auth and project settings
- **Authentication > Providers > Email:** keep "Confirm email" ON; set **minimum password
  length to 8** (the app enforces 8 for new passwords); enable leaked-password protection (Pro).
- **Authentication > Email Templates > Confirm signup:** paste
  `supabase/email_templates/confirm_signup.html` (must contain `{{ .Token }}`, no link).
- **Authentication > SMTP Settings:** configure a real SMTP provider (Resend, Postmark, SES...).
  Supabase's built-in mailer allows only a handful of emails per hour and only to team members.
- **Authentication > Rate limits:** keep defaults or tighten.
- Password reset sends an email *link*. Until you host a reset page, set `PUBLIC_APP_URL`
  at build time only if you have one; otherwise tell users to contact you (or build a reset flow).
- **Database > Replication:** Realtime must include `messages`, `notes`, `memories`,
  `plans`, `ourly_notifications` (migration 0003 adds them).
- **Project settings > API:** the app uses only the publishable key. Never ship the
  `service_role`/secret key.
- Upgrade to **Pro** for backups and to avoid free-tier pausing.

## 3. Create the release signing key (once)
```bash
keytool -genkey -v -keystore ~/ourly-upload-keystore.jks -keyalg RSA -keysize 2048 \
        -validity 10000 -alias ourly
```
Store the file and passwords in a password manager **and** an offline backup. Then:
```bash
cp android/key.properties.example android/key.properties   # git-ignored
# edit storeFile (absolute path recommended), passwords and alias
```
Without `android/key.properties` the build falls back to the debug key and prints a warning.
Such a build must never be published.

## 4. Optional: closed-app push notifications (Firebase)
Without this, alerts still work inside the app.
1. Firebase console: create a project, add an Android app with your application ID, download
   `google-services.json` into `android/app/`.
2. Enable the Firebase Cloud Messaging API. Project settings > Service accounts > generate a
   private key (JSON). Keep it private.
3. Supabase secrets (Dashboard > Edge Functions > Secrets, or CLI):
   ```bash
   supabase secrets set OURLY_PUSH_WEBHOOK_SECRET="$(openssl rand -hex 32)"
   supabase secrets set FCM_SERVICE_ACCOUNT_JSON="$(jq -c . service-account.json)"
   ```
4. Deploy: `supabase functions deploy notify-partner --no-verify-jwt`
   (the function authenticates with the secret header instead of a JWT).
5. Dashboard > Database > Webhooks > create: table `ourly_notifications`, event INSERT,
   type HTTP request POST to `https://<project-ref>.supabase.co/functions/v1/notify-partner`,
   headers `Content-Type: application/json` and `x-ourly-hook-secret: <the secret from step 3>`.
6. Rebuild, install, open the bell and tap **Enable alerts** on both phones.
Test: background the app on phone A, send a chat/note/plan from phone B. Test again after swiping
the app away. Check Edge Function logs and webhook responses if nothing arrives.

## 5. Verify, then build
```bash
flutter pub get            # also refreshes pubspec.lock for the updated dependencies
flutter analyze            # fix anything reported
flutter test
npm install --prefix tools && npm test --prefix tools
deno check supabase/functions/notify-partner/index.ts   # if Deno is installed
```
Build (bump `version:` in `pubspec.yaml` first; the number after `+` must increase each release):
```bash
flutter build apk --release        # sideloading:  build/app/outputs/flutter-apk/app-release.apk
flutter build appbundle --release  # Google Play:  build/app/outputs/bundle/release/app-release.aab
```
Check the build output does not print the "DEBUG key" warning.

## 6. Manual test checklist (two real phones, two accounts)
- [ ] Register, confirm email with code, sign out, sign in; wrong password shows an error.
- [ ] Create space on phone A, join with the code on phone B; both reach Home.
- [ ] Chat both ways; compare safety codes; reactions; read receipts; airplane-mode send error.
- [ ] Notes/Plans: add, edit, delete (only your own); partner completes a plan.
- [ ] Memories with photo (JPEG and PNG), zoom, delete; photo is not reachable without login.
- [ ] Notifications: bell badge, tap opens right tab; denied permission still works in-app.
- [ ] Rotate the phone, enlarge system font, use a tablet/landscape: no overflow or horizontal scroll.
- [ ] Kill the app offline and reopen: "Reconnect" screen, then recovery.
- [ ] Update prompt: set `app_config.latest_build=2` and see "Update now / Later"; set
      `minimum_build=2` and see the blocking screen (then reset).

## 7. Publish
- **Direct APK:** host the APK at an HTTPS URL, then
  `update public.app_config set latest_build=<n>, minimum_build=<m>, latest_version='<x.y.z>', update_url='https://...' where id=1;`
  Users install over the old app (same signing key and application ID). The app opens the link
  in the browser; it never installs silently.
- **Google Play:** create an app in Play Console, complete Data safety (email, photos, messages -
  encrypted in transit; chat end-to-end), Privacy policy URL (required), content rating, then
  upload the `.aab` to Internal testing first, then Production. Enable Play App Signing.
  Set `update_url` to the Play listing.

## 8. Operate and roll back
- Monitor: Supabase Logs (API, Auth, Edge Functions), Firebase console, Play vitals.
- Back up the database (Pro: daily; consider PITR) and the signing key.
- Roll back the app by publishing a **higher** versionCode with the previous code; Android
  cannot install a lower versionCode. Roll back SQL by restoring the backup taken in step 1.
- Rotate keys if leaked: webhook secret (`supabase secrets set`, update the webhook header),
  Firebase service account (create new key, delete old).
- Prune old notifications periodically (see `docs/DATABASE.md`).

## Known limitations to tell users
No chat key recovery (reinstall = lost history); one device per account; push is best effort;
password reset needs a hosted page or manual help; app builds are Android-only.
