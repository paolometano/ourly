import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_account.dart';
import 'package:our_app/services/ourly_location.dart';
import 'package:our_app/services/ourly_notifications.dart';
import 'package:our_app/services/ourly_plan_reminders.dart';
import 'package:our_app/services/ourly_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 10, 20, 12);
  Map<String, dynamic> fix({Duration age = Duration.zero}) => {
    'sharing': true,
    'latitude': 14.5995,
    'longitude': 120.9842,
    'updatedAt': Timestamp.fromDate(now.subtract(age)),
    'capturedAt': Timestamp.fromDate(now.subtract(age)),
  };

  test('only fresh, active, valid coordinates can appear on the map', () {
    expect(OurlyLocationFix.fromData(fix(), now)?.latitude, 14.5995);
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(seconds: 89)), now),
      isNotNull,
    );
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(seconds: 90)), now),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData(fix(age: const Duration(seconds: -31)), now),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData({...fix(), 'sharing': false}, now),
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
          now.subtract(const Duration(minutes: 3)),
        ),
      }, now),
      isNull,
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
      preferences.loadUser('bob');
      expect(preferences.enabled('Message Previews'), isTrue);
      preferences.loadUser('alice');
      expect(preferences.enabled('Message Previews'), isFalse);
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
