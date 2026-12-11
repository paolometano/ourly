# Ourly

The current Android app (`lib/main.dart` → `lib/ourly_firebase_app.dart`) uses
Firebase Auth, Cloud Firestore, FCM and Cloudinary. See
[Ourly V2 implementation, deployment and testing](docs/OURLY_V2.md).
Legacy Supabase files remain in the repository for migration history, but they
do not describe the current Flutter entry point. The active chat stores
couple-authorized plaintext in Cloud Firestore; it is **not end-to-end
encrypted**. Media currently uses a public Cloudinary delivery/upload model and
must not be described as private authenticated storage.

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

The active Firebase project is selected by `firebase_options.dart`,
`google-services.json`, and `.firebaserc`. Never deploy rules or backend code
without confirming the intended project first.

## Releasing

Follow **[docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)** step by step (database, Auth
settings, signing key, Firebase push, building, publishing, updates, rollback).

## Key behaviours

- **Accounts:** email + password; signup is confirmed with a code typed into the app.
- **Pairing:** one partner creates the space and shares a code; the other joins.
- **Shared content:** notes, memories, and plans; 30 items per page. Cloudinary
  media delivery URLs are public: anyone who obtains a URL can view that asset.
- **Chat:** plaintext Firestore documents protected by authentication and
  active-couple Security Rules; not end-to-end encrypted.
- **Alerts:** in-app inbox plus optional push (generic text only).
- **Updates:** the app checks the `app_config` table and can prompt or require an update.
