# Ourly Firebase remake (implementation preview)

This package replaces the original Supabase startup and screens with a new Firebase-based app and brighter UI. It includes email/password login, Google login, create/join pair via invite code, realtime chat, notes, plans with dates, memories with image uploads, and profile/sign out.

## Setup
1. Back up your existing project before replacing files. Copy `lib`, `pubspec.yaml`, `android`, and `web` into your project. Keep your existing local Android signing files and `google-services.json` if they are newer.
2. In Firebase Console, publish `firestore.rules` under Firestore > Rules and `storage.rules` under Storage > Rules. You need a Firebase Storage bucket provisioned before photo uploads work.
3. Run `flutter pub get`, `flutter analyze`, `flutter run`.
4. Create two test accounts, create a space on one, copy the invite code from Profile, and join from the second.

## Known limitations
- Not compiled or device-tested in this environment. Address analyzer/runtime errors before publishing.
- Push notifications, chat attachments, end-to-end encryption, scheduled reminders, update checks, and account recovery UI are not implemented in this version.
- Chat messages are stored in Firestore as plaintext. Do not describe this version as end-to-end encrypted.
- Pairing uses an invite code and a two-member document. Invite codes remain visible to anyone holding them; treat them as private.
- Security rules are a starting point and need emulator security tests before production.
- Old Supabase service code was removed from `lib` and its dependency from pubspec.yaml. Your old Supabase data is not migrated.
