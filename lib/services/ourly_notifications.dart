import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'ourly_preferences.dart';

@pragma('vm:entry-point')
Future<void> ourlyFirebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await OurlyPreferences.instance.initialize(observeBrightness: false);
  final uid = FirebaseAuth.instance.currentUser?.uid;
  OurlyPreferences.instance.loadUser(uid);
  await OurlyNotifications.instance.displayMessage(message);
}

String notificationPreferenceFor(Map<String, dynamic> data) =>
    switch (data['type']) {
      'chat' || 'message' || 'messages' => 'New Messages',
      'plan' || 'plans' =>
        data['category'] == 'Class' ? 'Class Reminders' : 'Plan Reminders',
      'note' || 'notes' => 'Note Alerts',
      'memory' || 'memories' => 'Shared Memories',
      _ => 'App Updates',
    };

/// FCM receiver and token registration. Sending push messages requires a trusted backend.
class OurlyNotifications with WidgetsBindingObserver {
  OurlyNotifications._();
  static final instance = OurlyNotifications._();

  final selectedTab = ValueNotifier<int?>(null);
  final _local = FlutterLocalNotificationsPlugin();
  final _messaging = FirebaseMessaging.instance;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _preferenceSubscription;
  String? _activeUid;
  String? _registeredToken;
  bool _initialized = false;
  bool _localReady = false;
  Future<void>? _localInitialization;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  final _contentSubscriptions =
      <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];
  final _displayedEvents = <String>{};
  String? _watchedCouple;

  Future<void> _initializeLocal() async {
    if (_localReady) return;
    try {
      await (_localInitialization ??= _configureLocal());
      _localReady = true;
    } catch (_) {
      _localInitialization = null;
      rethrow;
    }
  }

  Future<void> _configureLocal() async {
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
      ),
      onDidReceiveNotificationResponse: (response) =>
          _openTab(response.payload),
    );
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);
  }

  Future<void> displayMessage(RemoteMessage message) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null ||
        (message.data['recipientUid'] != null &&
            message.data['recipientUid'] != uid))
      return;
    final preferences = OurlyPreferences.instance;
    if (!preferences.enabled(notificationPreferenceFor(message.data))) return;
    final eventId = message.data['eventId'] as String?;
    if (eventId != null && !_displayedEvents.add(eventId)) return;
    try {
      await _initializeLocal();
      if (FirebaseAuth.instance.currentUser?.uid != uid) return;
      final isMessage =
          notificationPreferenceFor(message.data) == 'New Messages';
      final body = isMessage && !preferences.enabled('Message Previews')
          ? 'Open Ourly to read your partner’s message.'
          : message.notification?.body ??
                message.data['body'] ??
                'You have a new update';
      await _local.show(
        id:
            (message.data['eventId']?.hashCode ??
                    message.messageId?.hashCode ??
                    DateTime.now().millisecondsSinceEpoch)
                .abs()
                .remainder(2147483647),
        title: message.notification?.title ?? message.data['title'] ?? 'Ourly',
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'ourly_partner',
            'Ourly updates',
            channelDescription:
                'Messages, plans, notes and memories from your partner',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'ic_notification',
          ),
        ),
        payload: message.data['type'] ?? 'messages',
      );
      if (_displayedEvents.length > 200)
        _displayedEvents.remove(_displayedEvents.first);
    } catch (_) {
      if (eventId != null) _displayedEvents.remove(eventId);
      rethrow;
    }
  }

  Future<void> setPreference(String name, bool value) async {
    await OurlyPreferences.instance.setNotification(name, value);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .set({
          'notificationPreferences': {name: value},
        }, SetOptions(merge: true))
        .timeout(const Duration(seconds: 15));
  }

  static const _channel = AndroidNotificationChannel(
    'ourly_partner',
    'Ourly updates',
    description: 'Messages, plans, notes and memories from your partner',
    importance: Importance.high,
  );

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    FirebaseMessaging.onBackgroundMessage(ourlyFirebaseBackgroundHandler);
    // Attach receivers before optional native initialization can fail.
    _messageSubscription = FirebaseMessaging.onMessage.listen((message) async {
      try {
        await displayMessage(message);
      } catch (error) {
        debugPrint('Ourly foreground notification failed: $error');
      }
    });
    _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => _openTab(message.data['type']),
    );
    // Admin SDK sendEachForMulticast requires registration tokens. In messaging
    // 17, onRegistered emits installation IDs, which are a different address.
    // ignore: deprecated_member_use
    _tokenSubscription = _messaging.onTokenRefresh.listen((token) async {
      _registeredToken = token;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      try {
        if (uid != null) await _saveToken(uid, token);
      } catch (error) {
        debugPrint('Ourly notification token refresh failed: $error');
      }
    });
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user != null) {
        registerForUser(user.uid);
      } else {
        _activeUid = null;
        unawaited(_stopForegroundUpdates());
        _preferenceSubscription?.cancel();
        _preferenceSubscription = null;
        OurlyPreferences.instance.loadUser(null);
        unawaited(
          _local.cancelAll().catchError((Object error) {
            debugPrint('Ourly notification clear failed: $error');
          }),
        );
      }
    });
    try {
      await _initializeLocal();
      final initial = await _messaging.getInitialMessage();
      if (initial != null) _openTab(initial.data['type']);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _openTab(launch?.notificationResponse?.payload);
      }
    } catch (error) {
      debugPrint('Ourly notification launch setup failed: $error');
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    await _stopForegroundUpdates();
    await _tokenSubscription?.cancel();
    await _authSubscription?.cancel();
    await _preferenceSubscription?.cancel();
    await _messageSubscription?.cancel();
    await _openedSubscription?.cancel();
    _tokenSubscription = null;
    _authSubscription = null;
    _preferenceSubscription = null;
    _activeUid = null;
    _initialized = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (state == AppLifecycleState.resumed && uid != null) {
      unawaited(registerForUser(uid));
    }
  }

  void _openTab(String? type) {
    selectedTab.value = switch (type) {
      'chat' || 'message' || 'messages' => 1,
      'plan' || 'plans' => 2,
      'note' || 'notes' => 3,
      'memory' || 'memories' => 4,
      _ => 0,
    };
  }

  Future<void> registerForUser(String uid) async {
    try {
      if (OurlyPreferences.instance.uid != uid)
        OurlyPreferences.instance.loadUser(uid);
      if (_activeUid != uid) {
        _displayedEvents.clear();
        _activeUid = uid;
        await _preferenceSubscription?.cancel();
        _preferenceSubscription = FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .snapshots()
            .listen(
              (snapshot) {
                final cid = snapshot.data()?['coupleId'] as String?;
                if (_activeUid == uid && cid != _watchedCouple) {
                  unawaited(_watchForegroundUpdates(uid, cid));
                }
                final values = snapshot.data()?['notificationPreferences'];
                if (_activeUid == uid &&
                    OurlyPreferences.instance.uid == uid &&
                    values is Map<String, dynamic>)
                  OurlyPreferences.instance.applyRemoteNotifications(values);
              },
              onError: (Object error) =>
                  debugPrint('Ourly notification preference sync: $error'),
            );
      }
      await _messaging.requestPermission(alert: true, badge: true, sound: true);
      await _initializeLocal();
      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      // Keep the token API while the backend uses Admin SDK token delivery.
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      _registeredToken = token;
      if (token != null) await _saveToken(uid, token);
    } catch (e) {
      debugPrint('Ourly notification registration: $e');
    }
  }

  Future<void> _saveToken(String uid, String token) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid || _activeUid != uid)
      return;
    await FirebaseFirestore.instance.collection('users').doc(uid).set({
      'fcmTokens': FieldValue.arrayUnion([token]),
      'notificationUpdatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _stopForegroundUpdates() async {
    _watchedCouple = null;
    final previous = _contentSubscriptions.toList();
    _contentSubscriptions.clear();
    await Future.wait(previous.map((subscription) => subscription.cancel()));
  }

  Future<void> _watchForegroundUpdates(String uid, String? cid) async {
    await _stopForegroundUpdates();
    if (cid == null || _activeUid != uid) return;
    _watchedCouple = cid;
    final since = Timestamp.now();
    for (final kind in ['messages', 'plans', 'notes', 'memories']) {
      _contentSubscriptions.add(
        FirebaseFirestore.instance
            .collection('couples')
            .doc(cid)
            .collection(kind)
            .where('createdAt', isGreaterThan: since)
            .orderBy('createdAt', descending: true)
            .limit(50)
            .snapshots()
            .listen(
              (snapshot) async {
                if (snapshot.metadata.isFromCache ||
                    _activeUid != uid ||
                    _watchedCouple != cid)
                  return;
                final state = WidgetsBinding.instance.lifecycleState;
                if (state != null && state != AppLifecycleState.resumed) return;
                for (final change in snapshot.docChanges) {
                  if (change.type != DocumentChangeType.added ||
                      change.doc.metadata.hasPendingWrites)
                    continue;
                  final data = change.doc.data()!;
                  if ((data['senderId'] ?? data['authorId']) == uid) continue;
                  final title = switch (kind) {
                    'messages' => 'Your love sent a message',
                    'plans' => 'A new plan together',
                    'notes' => 'A note for you',
                    _ => 'A new memory together',
                  };
                  final body = kind == 'messages'
                      ? ((data['text'] as String?)?.isNotEmpty == true
                            ? data['text'] as String
                            : switch (data['type']) {
                                'image' => 'Photo',
                                'video' => 'Video',
                                'audio' => 'Voice note',
                                _ => 'New message',
                              })
                      : data['title'] as String? ??
                            'Open Ourly to see what is new.';
                  try {
                    await displayMessage(
                      RemoteMessage(
                        data: {
                          'recipientUid': uid,
                          'type': kind,
                          'category': data['category'] ?? '',
                          'eventId': '$cid/$kind/${change.doc.id}',
                          'title': title,
                          'body': body.length > 160
                              ? body.substring(0, 160)
                              : body,
                        },
                      ),
                    );
                  } catch (error) {
                    debugPrint('Ourly live notification failed: $error');
                  }
                }
              },
              onError: (Object error) =>
                  debugPrint('Ourly live updates failed: $error'),
            ),
      );
    }
  }

  Future<void> unregisterForUser(String uid) async {
    await _stopForegroundUpdates();
    await _preferenceSubscription?.cancel();
    _preferenceSubscription = null;
    _activeUid = null;
    try {
      await _local.cancelAll();
      final token = _registeredToken;
      if (token != null) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .set({
              'fcmTokens': FieldValue.arrayRemove([token]),
            }, SetOptions(merge: true))
            .timeout(const Duration(seconds: 5));
      }
    } catch (e) {
      debugPrint('Ourly notification sign-out cleanup: $e');
    }
    try {
      // ignore: deprecated_member_use
      await _messaging.deleteToken().timeout(const Duration(seconds: 5));
    } catch (error) {
      debugPrint('Ourly token unregister: $error');
    }
    _registeredToken = null;
  }
}
