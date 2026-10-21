import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';
import 'ourly_firebase_app.dart';
import 'services/ourly_notifications.dart';
import 'services/ourly_preferences.dart';
import 'widgets/ourly_startup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(
    OurlyStartup(
      initialize: () async {
        if (Firebase.apps.isEmpty)
          await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          );

        await OurlyPreferences.instance.initialize();

        // Keep Remember Me behavior before showing the app.
        final user = FirebaseAuth.instance.currentUser;

        if (!OurlyPreferences.instance.remember && user != null) {
          // Sign out first so notification cleanup cannot block startup.
          await FirebaseAuth.instance.signOut();
          unawaited(
            OurlyNotifications.instance.unregisterForUser(user.uid).catchError((
              Object error,
            ) {
              debugPrint('Notification cleanup failed: $error');
            }),
          );
        }
      },
      afterStartup: () => OurlyNotifications.instance.initialize(),
      child: const OurlyApp(),
    ),
  );
}
