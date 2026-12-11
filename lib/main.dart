import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'firebase_options.dart';
import 'ourly_firebase_app.dart';
import 'services/ourly_app_lock.dart';
import 'services/ourly_notifications.dart';
import 'services/ourly_location.dart';
import 'services/ourly_home_locations.dart';
import 'services/ourly_preferences.dart';
import 'widgets/ourly_startup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const mapboxAccessToken = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');
  if (mapboxAccessToken.trim().isEmpty) {
    debugPrint(
      'Mapbox access token is missing. '
      'Run with --dart-define=MAPBOX_ACCESS_TOKEN=<public-token>.',
    );
  } else {
    // MapboxOptions must be configured before the first MapWidget is built.
    MapboxOptions.setAccessToken(mapboxAccessToken);
  }

  runApp(
    OurlyStartup(
      initialize: () async {
        if (Firebase.apps.isEmpty)
          await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          );

        FirebaseFirestore.instance.settings = const Settings(
          persistenceEnabled: true,
          cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
        );

        await OurlyPreferences.instance.initialize();
        await OurlyAppLock.instance.initialize();

        // Keep Remember Me behavior before showing the app.
        final user = FirebaseAuth.instance.currentUser;

        if (!OurlyPreferences.instance.remember && user != null) {
          // Sign out first so notification cleanup cannot block startup.
          await OurlyForegroundLocationSharing.stopForUser(user.uid);
          await OurlyHomeLocations.disableGeofence();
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
