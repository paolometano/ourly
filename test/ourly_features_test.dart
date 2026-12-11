import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:our_app/services/ourly_account.dart';
import 'package:our_app/services/ourly_location.dart';
import 'package:our_app/services/ourly_notifications.dart';
import 'package:our_app/services/ourly_plan_reminders.dart';
import 'package:our_app/services/ourly_preferences.dart';
import 'package:our_app/services/ourly_smart_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 10, 20, 12);
  Map<String, dynamic> fix({Duration age = Duration.zero}) => {
    'sharingEnabled': true,
    'latitude': 14.5995,
    'longitude': 120.9842,
    'updatedAt': Timestamp.fromDate(now.subtract(age)),
    'capturedAt': Timestamp.fromDate(now.subtract(age)),
  };

  test('only fresh, active, valid coordinates can appear on the map', () {
    expect(OurlyLocationFix.fromData(fix(), now)?.latitude, 14.5995);
    expect(
      OurlyLocationFix.fromData(
        fix(age: const Duration(minutes: 5, seconds: 59)),
        now,
      ),
      isNotNull,
    );
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(minutes: 6)), now),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(seconds: -31)), now),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData({...fix(), 'sharingEnabled': false}, now),
      isNull,
    );
    expect(OurlyLocationFix.fromData({...fix(), 'latitude': 91}, now), isNull);
    expect(
      OurlyLocationFix.fromData({...fix(), 'longitude': double.nan}, now),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData({...fix(), 'capturedAt': null}, now),
      isNull,
    );
    // A newly acknowledged stale GPS capture must not look current.
    expect(
      OurlyLocationFix.fromData({
        ...fix(),
        'capturedAt': Timestamp.fromDate(
          now.subtract(const Duration(minutes: 7)),
        ),
      }, now),
      isNull,
    );
  });

  test('distance is approximate and stale locations never participate', () {
    final manila = OurlyLocationFix.fromData(fix(), now)!;
    final nearby = OurlyLocationFix(14.6004, 120.9842, updatedAt: now);
    expect(manila.distanceKmTo(nearby), closeTo(.1, .02));
    expect(
      approximateDistanceLabel(manila.distanceKmTo(nearby)),
      'About 100 m apart',
    );
    expect(manila.ageLabel(now), 'updated just now');
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(minutes: 6)), now),
      isNull,
    );
  });

  test('home distance reports valid, missing, disabled, and stale states', () {
    final valid = OurlyHomeDistanceStatus.fromLocations(
      locations: {
        'me': fix(),
        'partner': {...fix(), 'longitude': 121.0842},
      },
      uid: 'me',
      partnerUid: 'partner',
      now: now,
    );
    expect(valid.available, isTrue);
    expect(valid.message, contains('km apart'));

    final missing = OurlyHomeDistanceStatus.fromLocations(
      locations: {'me': fix()},
      uid: 'me',
      partnerUid: 'partner',
      now: now,
    );
    expect(missing.available, isFalse);
    expect(missing.message, contains('fresh locations'));

    final disabled = OurlyHomeDistanceStatus.fromLocations(
      locations: {
        'me': fix(),
        'partner': {...fix(), 'sharingEnabled': false},
      },
      uid: 'me',
      partnerUid: 'partner',
      now: now,
    );
    expect(disabled.message, contains('sharing is off'));

    final stale = OurlyHomeDistanceStatus.fromLocations(
      locations: {
        'me': fix(),
        'partner': fix(age: const Duration(minutes: 6)),
      },
      uid: 'me',
      partnerUid: 'partner',
      now: now,
    );
    expect(stale.available, isFalse);
    expect(stale.message, contains('fresh locations'));
  });

  test('location permission denial stays private and explains recovery', () {
    expect(
      locationPermissionProblem(LocationPermission.denied),
      contains('stays private'),
    );
    expect(
      locationPermissionProblem(LocationPermission.deniedForever),
      contains('app settings'),
    );
    expect(locationPermissionProblem(LocationPermission.whileInUse), isNull);
  });

  test('location permission never substitutes for partner-sharing consent', () {
    expect(
      canResumeOurlyLocationSharing(false, LocationPermission.whileInUse),
      isFalse,
    );
    expect(
      canResumeOurlyLocationSharing(true, LocationPermission.denied),
      isFalse,
    );
    expect(
      canResumeOurlyLocationSharing(true, LocationPermission.whileInUse),
      isTrue,
    );
    expect(
      hasOurlyBackgroundLocationPermission(LocationPermission.denied),
      isFalse,
    );
    expect(
      OurlyForegroundLocationSharing.consentKey('alice', 'couple-a'),
      isNot(OurlyForegroundLocationSharing.consentKey('alice', 'couple-b')),
    );
  });

  test('24/7 consent survives normal Android background lifecycle states', () {
    for (final lifecycle in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      expect(
        shouldKeepOurlySharingForLifecycle(
          lifecycle: lifecycle,
          consent: true,
          backgroundPermission: true,
        ),
        isTrue,
      );
    }
    expect(
      shouldKeepOurlySharingForLifecycle(
        lifecycle: AppLifecycleState.paused,
        consent: false,
        backgroundPermission: true,
      ),
      isFalse,
    );
    expect(
      shouldKeepOurlySharingForLifecycle(
        lifecycle: AppLifecycleState.paused,
        consent: true,
        backgroundPermission: false,
      ),
      isFalse,
    );
  });

  test('logout clears every persisted 24/7 consent for that account', () async {
    SharedPreferences.setMockInitialValues({
      OurlyForegroundLocationSharing.consentKey('alice', 'couple-a'): true,
      OurlyForegroundLocationSharing.consentKey('alice', 'couple-b'): true,
      OurlyForegroundLocationSharing.consentKey('bob', 'couple-b'): true,
    });
    await OurlyForegroundLocationSharing.stopForUser('alice');
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getBool(
        OurlyForegroundLocationSharing.consentKey('alice', 'couple-a'),
      ),
      isNull,
    );
    expect(
      preferences.getBool(
        OurlyForegroundLocationSharing.consentKey('alice', 'couple-b'),
      ),
      isNull,
    );
    expect(
      preferences.getBool(
        OurlyForegroundLocationSharing.consentKey('bob', 'couple-b'),
      ),
      isTrue,
    );
  });

  test(
    'reminders handle AM/PM, 24-hour input, date-only plans, and past dates',
    () {
      final date = DateTime(2026, 10, 21);
      expect(
        planReminderAt(date, '7:00 PM', now),
        DateTime(2026, 10, 21, 18, 45),
      );
      expect(
        planReminderAt(date, '12:00 PM', now),
        DateTime(2026, 10, 21, 11, 45),
      );
      expect(
        planReminderAt(date, '12:00 AM', now),
        DateTime(2026, 10, 20, 23, 45),
      );
      expect(
        planReminderAt(date, '19:30', now),
        DateTime(2026, 10, 21, 19, 15),
      );
      expect(planReminderAt(date, '', now), DateTime(2026, 10, 21, 8, 45));
      expect(planReminderAt(DateTime(2026, 10, 19), '7:00 PM', now), isNull);
    },
  );

  test('smart reminder leads are deterministic and future-only', () {
    final event = DateTime(2026, 10, 28, 9);
    expect(
      OurlySmartReminders.scheduleTimes(
        event: event,
        leadMinutes: const [0, 60, 1440, 10080, 1440],
        now: DateTime(2026, 10, 26, 8),
      ),
      [DateTime(2026, 10, 27, 9), DateTime(2026, 10, 28, 8), event],
    );
    final key = OurlySmartReminders.eventKey('plans', 'abc', 60);
    expect(ourlyNotificationId(key), ourlyNotificationId(key));
  });

  test('smart reminders respect local time and leap recurrence', () {
    expect(
      OurlySmartReminders.eventTime(DateTime(2026, 10, 28), '7:30 PM'),
      DateTime(2026, 10, 28, 19, 30),
    );
    expect(
      OurlySmartReminders.annualEvent(
        DateTime(2024, 2, 29),
        DateTime(2025, 3, 1),
      ),
      DateTime(2026, 2, 28, 9),
    );
  });

  test('notification types select the matching independent setting', () {
    expect(notificationPreferenceFor({'type': 'messages'}), 'New Messages');
    expect(
      notificationPreferenceFor({'type': 'plans', 'category': 'Class'}),
      'Class Reminders',
    );
    expect(notificationPreferenceFor({'type': 'plans'}), 'Plan Reminders');
    expect(notificationPreferenceFor({'type': 'notes'}), 'Note Alerts');
    expect(notificationPreferenceFor({'type': 'memories'}), 'Shared Memories');
    expect(notificationPreferenceFor({'type': 'update'}), 'App Updates');
  });

  test('data export recursively serializes Firestore timestamps', () {
    expect(
      OurlyAccount.exportValue({
        'date': Timestamp.fromDate(now),
        'items': [
          {'createdAt': Timestamp.fromDate(now)},
          'a note',
        ],
        'count': 3,
      }),
      {
        'date': now.toUtc().toIso8601String(),
        'items': [
          {'createdAt': now.toUtc().toIso8601String()},
          'a note',
        ],
        'count': 3,
      },
    );
  });

  test(
    'appearance, language, and remember-me choices survive reload',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = OurlyPreferences.instance;
      await preferences.initialize();
      await preferences.setTheme(ThemeMode.dark);
      await preferences.setLanguage('fil');
      await preferences.setRemember(false);
      await preferences.initialize();
      expect(preferences.themeMode, ThemeMode.dark);
      expect(preferences.language, 'fil');
      expect(preferences.remember, isFalse);
      expect(preferences.translate('Plans'), 'Mga Plano');
      expect(preferences.translate('My own note title'), 'My own note title');
    },
  );

  test(
    'notification preferences remain scoped to the signed-in account',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = OurlyPreferences.instance;
      await preferences.initialize();
      preferences.loadUser('alice');
      await preferences.setNotification('Message Previews', false);
      await preferences.toggleReminderLead(60);
      preferences.loadUser('bob');
      expect(preferences.enabled('Message Previews'), isTrue);
      expect(preferences.reminderLeadMinutes, {1440});
      preferences.loadUser('alice');
      expect(preferences.enabled('Message Previews'), isFalse);
      expect(preferences.reminderLeadMinutes, {1440, 60});
      await preferences.applyRemoteNotifications({
        'New Messages': false,
        'Note Alerts': 'invalid',
      });
      expect(preferences.enabled('New Messages'), isFalse);
      expect(preferences.enabled('Note Alerts'), isTrue);
      preferences.loadUser(null);
      expect(preferences.enabled('Message Previews'), isTrue);
    },
  );

  test('corrupt local notification settings recover to defaults', () async {
    SharedPreferences.setMockInitialValues({
      'notifications.alice': 'invalid json',
    });
    final preferences = OurlyPreferences.instance;
    await preferences.initialize();
    preferences.loadUser('alice');
    expect(preferences.enabled('New Messages'), isTrue);
  });
}
