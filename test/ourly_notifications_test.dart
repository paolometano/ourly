import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:our_app/services/ourly_notifications.dart';
import 'package:our_app/services/ourly_preferences.dart';
import 'package:our_app/widgets/ourly_notification_bell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends FirebaseAuthPlatform {
  late final _user = _User(this);
  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) => this;
  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;
  @override
  UserPlatform? get currentUser => _user;
}

class _MultiFactor extends MultiFactorPlatform {
  _MultiFactor(super.auth);
}

class _User extends UserPlatform {
  _User(FirebaseAuthPlatform auth)
    : super(
        auth,
        _MultiFactor(auth),
        InternalUserDetails(
          userInfo: InternalUserInfo(
            uid: 'alice',
            isAnonymous: false,
            isEmailVerified: true,
          ),
          providerData: [],
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  final shown = <Map<dynamic, dynamic>>[];
  final cancelled = <Map<dynamic, dynamic>>[];
  var failInitialization = true;
  var initializationAttempts = 0;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _Auth();
    SharedPreferences.setMockInitialValues({});
    await OurlyPreferences.instance.initialize();
    OurlyPreferences.instance.loadUser('alice');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async {
            if (call.method == 'initialize') {
              initializationAttempts++;
              if (failInitialization) {
                failInitialization = false;
                throw PlatformException(code: 'temporary-native-error');
              }
              return true;
            }
            if (call.method == 'show')
              shown.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            if (call.method == 'cancel')
              cancelled.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            return null;
          },
        );
  });

  tearDownAll(() async {
    await OurlyNotifications.instance.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'failed native setup retries; push and live updates display once',
    () async {
      const event = RemoteMessage(
        data: {
          'type': 'messages',
          'recipientUid': 'alice',
          'eventId': 'couple/messages/one',
          'title': 'A message',
          'body': 'Private text',
        },
      );
      await expectLater(
        OurlyNotifications.instance.displayMessage(event),
        throwsA(isA<PlatformException>()),
      );
      await OurlyNotifications.instance.displayMessage(event);
      await OurlyNotifications.instance.displayMessage(event);
      expect(initializationAttempts, 2);
      expect(shown, hasLength(1));
      expect(shown.single['body'], 'Private text');
    },
  );

  test('another account and disabled categories never display', () async {
    final before = shown.length;
    await OurlyNotifications.instance.displayMessage(
      const RemoteMessage(
        data: {
          'type': 'messages',
          'recipientUid': 'bob',
          'eventId': 'wrong-account',
        },
      ),
    );
    await OurlyPreferences.instance.setNotification('Note Alerts', false);
    await OurlyNotifications.instance.displayMessage(
      const RemoteMessage(
        data: {
          'type': 'notes',
          'recipientUid': 'alice',
          'eventId': 'muted-note',
        },
      ),
    );
    expect(shown.length, before);
  });

  test('foreground messages respect hidden previews', () async {
    await OurlyPreferences.instance.setNotification('Message Previews', false);
    await OurlyNotifications.instance.displayMessage(
      const RemoteMessage(
        data: {
          'type': 'messages',
          'recipientUid': 'alice',
          'eventId': 'hidden-preview',
          'body': 'Private text',
        },
      ),
    );
    expect(shown.last['body'], isNot(contains('Private text')));
    expect(shown.last['body'], contains('Open Ourly'));
  });

  test('own actions are suppressed and event IDs are stable', () async {
    final before = shown.length;
    await OurlyNotifications.instance.displayMessage(
      const RemoteMessage(
        data: {
          'type': 'messages',
          'senderUid': 'alice',
          'recipientUid': 'alice',
          'eventId': 'own-action',
        },
      ),
    );
    expect(shown.length, before);
    expect(
      ourlyNotificationId('couple/messages/one'),
      ourlyNotificationId('couple/messages/one'),
    );
    expect(
      ourlyNotificationId('couple/messages/one'),
      isNot(ourlyNotificationId('couple/messages/two')),
    );
  });

  test('read chat cancellation targets the local ID and FCM tag', () async {
    cancelled.clear();
    const eventId = 'couple/messages/one';
    final fcmTag = List.filled(64, 'a').join();

    await OurlyNotifications.instance.cancelChatNotification(
      eventId,
      fcmTag: fcmTag,
    );

    expect(cancelled, hasLength(2));
    expect(cancelled[0]['id'], ourlyNotificationId(eventId));
    expect(cancelled[0]['tag'], isNull);
    expect(cancelled[1], {'id': 0, 'tag': fcmTag});
  });

  testWidgets('the open conversation suppresses its foreground alert', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = null;
    final before = shown.length;
    OurlyNotifications.instance.setActiveChat('couple', atLatest: true);
    await OurlyNotifications.instance.displayMessage(
      const RemoteMessage(
        data: {
          'type': 'messages',
          'recipientUid': 'alice',
          'coupleId': 'couple',
          'eventId': 'couple/messages/current',
        },
      ),
    );
    OurlyNotifications.instance.setActiveChat(null);

    expect(shown.length, before);
  });

  test(
    'a persisted event is suppressed after an isolate or app restart',
    () async {
      final storage = await SharedPreferences.getInstance();
      await storage.setStringList('notificationEvents.alice', [
        'persisted-event',
      ]);
      final before = shown.length;
      await OurlyNotifications.instance.displayMessage(
        const RemoteMessage(
          data: {
            'type': 'messages',
            'recipientUid': 'alice',
            'eventId': 'persisted-event',
          },
        ),
      );
      expect(shown.length, before);
    },
  );

  testWidgets('notification badge hides zero and caps counts at 9+', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [OurlyNotificationBell(onPressed: () {})]),
        ),
      ),
    );
    final count = OurlyNotifications.instance.unreadCount;
    count.value = 0;
    await tester.pump();
    expect(find.text('0'), findsNothing);
    expect(find.text('9+'), findsNothing);
    count.value = 2;
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    count.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    count.value = 9;
    await tester.pump();
    expect(find.text('9'), findsOneWidget);
    count.value = 10;
    await tester.pump();
    expect(find.text('9+'), findsOneWidget);
    count.value = 0;
  });

  test('notification types route to their matching bottom section', () {
    expect(notificationTabForType('messages'), 1);
    expect(notificationTabForType('chat'), 1);
    expect(notificationTabForType('plans'), 2);
    expect(notificationTabForType('notes'), 3);
    expect(notificationTabForType('memories'), 4);
    expect(notificationTabForType('unknown'), 0);
    expect(notificationTypeForTab(1), 'messages');
    expect(notificationTypeForTab(2), 'plans');
    expect(notificationTypeForTab(3), 'notes');
    expect(notificationTypeForTab(4), 'memories');
    expect(notificationTypeForTab(0), isNull);
  });
}
