# Ourly

A private shared space for two people: love notes, photo memories, plans, and an
end-to-end encrypted chat. Android app built with Flutter, backed by Supabase
(Postgres, Auth, Storage, Realtime, Edge Functions) and Firebase Cloud Messaging
for closed-app alerts.

## Project layout

```
ourly/
├── lib/
│   ├── main.dart                 App entry, theme, routing, sign-in/register/code screens
│   ├── config/                   Build-time configuration (Supabase URL/key)
│   ├── models/                   Plain data classes (chat)
│   ├── services/                 All backend access and business logic (no UI)
│   ├── screens/                  Full-page UI (setup flow, shared space, content, chat)
│   └── widgets/                  Reusable UI pieces (update gate)
├── test/                         Dart unit + widget tests
├── android/                      Android project (signing, manifest, icons)
├── supabase/
│   ├── migrations/               Ordered, re-runnable SQL (apply in file order)
│   ├── functions/notify-partner/ Edge Function that sends push notifications
│   ├── email_templates/          Signup email template (code, no link)
│   ├── audit_schema.sql          Read-only production audit queries
│   └── inspect_schema.sql        Read-only schema dump for debugging
├── tools/                        Database tests (isolated PostgreSQL, never touches live data)
├── docs/                         DEPLOYMENT.md, DATABASE.md, CHAT_PROTOCOL.md
└── .github/workflows/ci.yml      Analyze, test, build on every push
```

## Quick start (development)

Requirements: Flutter (stable, Dart >= 3.13), Android SDK, JDK 17, Node 22.

```bash
flutter pub get
flutter analyze
flutter test
npm install --prefix tools && npm test --prefix tools   # database tests
flutter run                                             # connected Android device
```

The app talks to the Supabase project in `lib/config/supabase_config.dart`.
Point it at another project without editing code:

```bash
flutter run --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
            --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

## Releasing

Follow **[docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)** step by step (database, Auth
settings, signing key, Firebase push, building, publishing, updates, rollback).

## Key behaviours

- **Accounts:** email + password; signup is confirmed with a code typed into the app.
- **Pairing:** one partner creates the space and shares a code; the other joins.
- **Shared content:** notes, memories (private photos), plans; 30 items per page.
- **Chat:** encrypted on the device; the server only stores ciphertext
  ([protocol](docs/CHAT_PROTOCOL.md)). Private keys never leave the phone and
  cannot be recovered after reinstalling.
- **Alerts:** in-app inbox plus optional push (generic text only).
- **Updates:** the app checks the `app_config` table and can prompt or require an update.
