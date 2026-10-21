import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:our_app/services/ourly_notifications.dart';
import 'package:our_app/services/ourly_preferences.dart';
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
}
