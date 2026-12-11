import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'ourly_preferences.dart';

@pragma('vm:entry-point')
Future<void> ourlyFirebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  if (message.notification != null) return;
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
      'distance' || 'departure' => 'Home Departure Alerts',
      _ => 'App Updates',
    };

/// Stable across Dart isolates and launches, so retried pushes replace the same
/// Android notification rather than producing multiple tray entries.
int ourlyNotificationId(String event) {
  var hash = 2166136261;
  for (final unit in event.codeUnits) {
    hash = ((hash ^ unit) * 16777619) & 0x7fffffff;
  }
  return hash;
}

String? unreadNotificationBadgeLabel(int count) {
  if (count <= 0) return null;
  return count > 9 ? '9+' : '$count';
}

int notificationTabForType(String? type) => switch (type) {
  'chat' || 'message' || 'messages' => 1,
  'plan' || 'plans' => 2,
  'note' || 'notes' => 3,
  'memory' || 'memories' => 4,
  'distance' || 'departure' => 0,
  _ => 0,
};

String? notificationTypeForTab(int tab) => switch (tab) {
  1 => 'messages',
  2 => 'plans',
  3 => 'notes',
  4 => 'memories',
  _ => null,
};

bool notificationTypesMatch(Object? actual, String expected) =>
    switch (actual) {
      'chat' || 'message' || 'messages' => expected == 'messages',
      'plan' || 'plans' => expected == 'plans',
      'note' || 'notes' => expected == 'notes',
      'memory' || 'memories' => expected == 'memories',
      _ => false,
    };

/// FCM receiver and token registration. Sending push messages requires a trusted backend.
class OurlyNotifications with WidgetsBindingObserver {
  OurlyNotifications._();
  static final instance = OurlyNotifications._();

  final selectedTab = ValueNotifier<int?>(null);
  final distanceRequested = ValueNotifier<int>(0);
  final unreadCount = ValueNotifier<int>(0);
  final _local = FlutterLocalNotificationsPlugin();
  final _messaging = FirebaseMessaging.instance;
  static const _workerUrl = String.fromEnvironment(
    'OURLY_NOTIFICATION_WORKER_URL',
    defaultValue:
        'https://ourly-notifications.paomedelmetano.workers.dev/deliver',
  );
  static const _webVapidKey = String.fromEnvironment('FIREBASE_WEB_VAPID_KEY');
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _preferenceSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _unreadNotificationsSubscription;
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
  String? _activeChatCoupleId;
  bool _activeChatAtLatest = false;
  int _watchGeneration = 0;
  Map<String, dynamic>? _pendingRoute;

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
    tz_data.initializeTimeZones();
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
      ),
      onDidReceiveNotificationResponse: (response) =>
          _openPayload(response.payload),
    );
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);
  }

  Future<void> scheduleSmartReminder({
    required String eventKey,
    required DateTime scheduledAt,
    required String title,
    required String body,
    required String type,
    required String coupleId,
  }) async {
    if (scheduledAt.isBefore(DateTime.now())) return;
    await _initializeLocal();
    await _local.zonedSchedule(
      id: ourlyNotificationId(eventKey),
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(scheduledAt.toUtc(), tz.UTC),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'ourly_reminders',
          'Ourly reminders',
          channelDescription: 'Plans, notes, special dates and milestones',
          importance: Importance.high,
          priority: Priority.high,
          onlyAlertOnce: true,
          icon: 'ic_notification',
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: jsonEncode({
        'type': type,
        'coupleId': coupleId,
        'eventId': eventKey,
      }),
    );
  }

  Future<void> cancelSmartReminder(String eventKey) async {
    await _initializeLocal();
    await _local.cancel(id: ourlyNotificationId(eventKey));
  }

  Future<void> displayMessage(RemoteMessage message) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null ||
        message.data['senderUid'] == uid ||
        (message.data['recipientUid'] != null &&
            message.data['recipientUid'] != uid))
      return;
    final preferences = OurlyPreferences.instance;
    if (!preferences.enabled(notificationPreferenceFor(message.data))) return;
    final eventId = message.data['eventId'] as String?;
    final isMessage = notificationPreferenceFor(message.data) == 'New Messages';
    final coupleId = message.data['coupleId'];
    if (isMessage &&
        coupleId is String &&
        _activeChatCoupleId == coupleId &&
        _activeChatAtLatest &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed)) {
      final notificationId = message.data['notificationId'];
      if (eventId != null && notificationId is String) {
        await dismissChatNotificationIfRead(
          uid: uid,
          coupleId: coupleId,
          eventId: eventId,
          notificationId: notificationId,
        );
      }
      return;
    }
    if (eventId != null && !_displayedEvents.add(eventId)) return;
    try {
      final storage = await SharedPreferences.getInstance();
      await storage.reload();
      final recent =
          storage.getStringList('notificationEvents.$uid') ?? <String>[];
      if (eventId != null && recent.contains(eventId)) return;
      await _initializeLocal();
      if (FirebaseAuth.instance.currentUser?.uid != uid) return;
      final body = isMessage && !preferences.enabled('Message Previews')
          ? 'Open Ourly to read your partner’s message.'
          : message.notification?.body ??
                message.data['body'] ??
                'You have a new update';
      await _local.show(
        id: ourlyNotificationId(
          eventId ??
              message.messageId ??
              DateTime.now().microsecondsSinceEpoch.toString(),
        ),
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
            onlyAlertOnce: true,
            icon: 'ic_notification',
          ),
        ),
        payload: jsonEncode({
          'type': message.data['type'] ?? 'messages',
          'recipientUid': uid,
          'coupleId': message.data['coupleId'],
          'notificationId': message.data['notificationId'],
        }),
      );
      if (eventId != null) {
        recent.add(eventId);
        await storage.setStringList(
          'notificationEvents.$uid',
          recent.skip(recent.length > 200 ? recent.length - 200 : 0).toList(),
        );
      }
      if (_displayedEvents.length > 200)
        _displayedEvents.remove(_displayedEvents.first);
    } catch (_) {
      if (eventId != null) _displayedEvents.remove(eventId);
      rethrow;
    }
  }

  void setActiveChat(String? coupleId, {bool atLatest = false}) {
    _activeChatCoupleId = coupleId;
    _activeChatAtLatest = coupleId != null && atLatest;
  }

  Future<void> cancelChatNotification(String eventId, {String? fcmTag}) async {
    await _initializeLocal();
    await _local.cancel(id: ourlyNotificationId(eventId));
    if (defaultTargetPlatform == TargetPlatform.android &&
        fcmTag != null &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(fcmTag)) {
      // FCM posts tagged notifications with Android ID 0.
      await _local.cancel(id: 0, tag: fcmTag);
    }
  }

  Future<void> dismissReadChatNotifications({
    required String uid,
    required String coupleId,
  }) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid) return;
    final notifications = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications');
    final prefix = '$coupleId/messages/';
    DocumentSnapshot<Map<String, dynamic>>? cursor;
    var hasMore = true;
    while (hasMore) {
      if (FirebaseAuth.instance.currentUser?.uid != uid) return;
      Query<Map<String, dynamic>> query = notifications
          .where('readAt', isNull: true)
          .limit(100);
      if (cursor != null) query = query.startAfterDocument(cursor);
      final page = await query.get();
      if (page.docs.isEmpty) return;
      final batch = FirebaseFirestore.instance.batch();
      var changed = 0;
      for (final notification in page.docs) {
        final data = notification.data();
        final eventId = data['eventId'];
        if (data['type'] != 'messages' ||
            data['coupleId'] != coupleId ||
            eventId is! String ||
            !eventId.startsWith(prefix)) {
          continue;
        }
        await cancelChatNotification(eventId, fcmTag: notification.id);
        batch.update(notification.reference, {
          'readAt': FieldValue.serverTimestamp(),
        });
        changed++;
      }
      if (changed > 0) await batch.commit();
      cursor = page.docs.last;
      hasMore = page.docs.length == 100;
    }
  }

  Future<void> dismissChatNotificationIfRead({
    required String uid,
    required String coupleId,
    required String eventId,
    required String notificationId,
  }) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(notificationId)) {
      return;
    }
    final prefix = '$coupleId/messages/';
    if (!eventId.startsWith(prefix) || eventId.length == prefix.length) return;
    final notificationRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .doc(notificationId);
    final messageRef = FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .collection('messages')
        .doc(eventId.substring(prefix.length));
    final readRef = FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .collection('reads')
        .doc(uid);
    final notification = await notificationRef.get();
    final data = notification.data();
    if (!notification.exists ||
        data?['type'] != 'messages' ||
        data?['coupleId'] != coupleId ||
        data?['eventId'] != eventId) {
      return;
    }
    if (data?['readAt'] == null) {
      final messageAndRead = await Future.wait([
        messageRef.get(),
        readRef.get(),
      ]);
      final messageAt = messageAndRead[0].data()?['createdAt'];
      final readAt = messageAndRead[1].data()?['readAt'];
      if (messageAt is! Timestamp ||
          readAt is! Timestamp ||
          readAt.compareTo(messageAt) < 0) {
        return;
      }
    }
    await cancelChatNotification(eventId, fcmTag: notificationId);
    await markNotificationRead(uid, notificationId);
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

  Future<void> requestDelivery({
    required String coupleId,
    required String kind,
    required String documentId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null ||
        !['messages', 'plans', 'notes', 'memories'].contains(kind)) {
      return;
    }
    try {
      final token = await user.getIdToken();
      if (token == null || FirebaseAuth.instance.currentUser?.uid != user.uid) {
        return;
      }
      final result = await http
          .post(
            Uri.parse(_workerUrl),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'coupleId': coupleId,
              'kind': kind,
              'documentId': documentId,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (result.statusCode < 200 || result.statusCode >= 300) {
        debugPrint(
          'Ourly notification delivery request returned HTTP ${result.statusCode}.',
        );
      }
    } catch (error) {
      debugPrint('Ourly notification delivery request failed: $error');
    }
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
      (message) => unawaited(_routeNotification(message.data)),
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
        setActiveChat(null);
        _pendingRoute = null;
        unreadCount.value = 0;
        unawaited(_stopForegroundUpdates());
        _preferenceSubscription?.cancel();
        _preferenceSubscription = null;
        _unreadNotificationsSubscription?.cancel();
        _unreadNotificationsSubscription = null;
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
      if (initial != null) await _routeNotification(initial.data);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _openPayload(launch?.notificationResponse?.payload);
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
    await _unreadNotificationsSubscription?.cancel();
    _tokenSubscription = null;
    _authSubscription = null;
    _preferenceSubscription = null;
    _unreadNotificationsSubscription = null;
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
    selectedTab.value = notificationTabForType(type);
    if (type == 'distance' || type == 'departure') {
      distanceRequested.value++;
    }
  }

  void _openPayload(String? payload) {
    if (payload == null) return;
    try {
      final data = jsonDecode(payload);
      if (data is Map<String, dynamic>) unawaited(_routeNotification(data));
    } catch (_) {
      // Notifications created by the previous app version used a plain type.
      if (FirebaseAuth.instance.currentUser != null) _openTab(payload);
    }
  }

  Future<void> _routeNotification(Map<String, dynamic> data) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      _pendingRoute = Map<String, dynamic>.from(data);
      return;
    }
    if (data['recipientUid'] != null && data['recipientUid'] != uid) return;
    try {
      if (data['coupleId'] is String) {
        final profile = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get();
        if (profile.data()?['coupleId'] != data['coupleId']) return;
      }
      if (FirebaseAuth.instance.currentUser?.uid != uid) return;
      final notificationId = data['notificationId'];
      if (notificationId is String) {
        try {
          await markNotificationRead(uid, notificationId);
        } catch (error) {
          debugPrint('Ourly notification read update failed: $error');
        }
      }
      if (FirebaseAuth.instance.currentUser?.uid == uid)
        _openTab(data['type'] as String?);
    } catch (error) {
      debugPrint('Ourly notification routing failed: $error');
    }
  }

  Future<void> registerForUser(String uid) async {
    try {
      if (OurlyPreferences.instance.uid != uid)
        OurlyPreferences.instance.loadUser(uid);
      if (_activeUid != uid) {
        _displayedEvents.clear();
        _activeUid = uid;
        setActiveChat(null);
        await _preferenceSubscription?.cancel();
        await _unreadNotificationsSubscription?.cancel();
        unreadCount.value = 0;
        _unreadNotificationsSubscription = FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('notifications')
            .where('readAt', isNull: true)
            .limit(10)
            .snapshots()
            .listen(
              (snapshot) => unreadCount.value = snapshot.docs.length,
              onError: (Object error) => debugPrint(
                'Ourly unread notification updates failed: $error',
              ),
            );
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
                final pendingRoute = _pendingRoute;
                if (_activeUid == uid && pendingRoute != null) {
                  _pendingRoute = null;
                  unawaited(_routeNotification(pendingRoute));
                }
              },
              onError: (Object error) =>
                  debugPrint('Ourly notification preference sync: $error'),
            );
      }
      final permission = await _messaging.getNotificationSettings();
      if (permission.authorizationStatus == AuthorizationStatus.notDetermined) {
        await _messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      await _initializeLocal();
      if (kIsWeb && _webVapidKey.trim().isEmpty) {
        debugPrint(
          'Web push is not configured; provide FIREBASE_WEB_VAPID_KEY at build time.',
        );
        return;
      }
      // Keep the token API while the backend uses Admin SDK token delivery.
      // ignore: deprecated_member_use
      final token = await _messaging.getToken(
        vapidKey: kIsWeb ? _webVapidKey : null,
        serviceWorkerScriptPath: kIsWeb ? '/firebase-messaging-sw.js' : null,
      );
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

  Future<void> markNotificationRead(String uid, String notificationId) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(notificationId)) {
      return;
    }
    final ref = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .doc(notificationId);
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(ref);
      if (!snapshot.exists || snapshot.data()?['readAt'] != null) return;
      transaction.update(ref, {'readAt': FieldValue.serverTimestamp()});
    });
  }

  Future<void> markAllNotificationsRead(String uid) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid) return;
    final notifications = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications');
    while (FirebaseAuth.instance.currentUser?.uid == uid) {
      final unread = await notifications
          .where('readAt', isNull: true)
          .limit(100)
          .get(const GetOptions(source: Source.server));
      if (unread.docs.isEmpty) return;
      final batch = FirebaseFirestore.instance.batch();
      for (final notification in unread.docs) {
        batch.update(notification.reference, {
          'readAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      if (unread.docs.length < 100) return;
    }
  }

  Future<void> markNotificationsReadForType(String uid, String type) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid ||
        !const {'messages', 'plans', 'notes', 'memories'}.contains(type)) {
      return;
    }
    final notifications = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications');
    DocumentSnapshot<Map<String, dynamic>>? cursor;
    while (FirebaseAuth.instance.currentUser?.uid == uid) {
      Query<Map<String, dynamic>> query = notifications
          .where('readAt', isNull: true)
          .limit(100);
      if (cursor != null) query = query.startAfterDocument(cursor);
      final unread = await query.get(const GetOptions(source: Source.server));
      if (unread.docs.isEmpty) return;
      final batch = FirebaseFirestore.instance.batch();
      var changed = 0;
      for (final notification in unread.docs) {
        final data = notification.data();
        if (!notificationTypesMatch(data['type'], type)) continue;
        final eventId = data['eventId'];
        if (eventId is String && eventId.isNotEmpty) {
          try {
            await cancelChatNotification(eventId, fcmTag: notification.id);
          } catch (error) {
            debugPrint('Ourly notification dismissal failed: $error');
          }
        }
        batch.update(notification.reference, {
          'readAt': FieldValue.serverTimestamp(),
        });
        changed++;
      }
      if (changed > 0) await batch.commit();
      if (unread.docs.length < 100) return;
      cursor = unread.docs.last;
    }
  }

  Future<void> _stopForegroundUpdates() async {
    _watchGeneration++;
    _watchedCouple = null;
    final previous = _contentSubscriptions.toList();
    _contentSubscriptions.clear();
    await Future.wait(previous.map((subscription) => subscription.cancel()));
  }

  Future<void> _watchForegroundUpdates(String uid, String? cid) async {
    final stopping = _stopForegroundUpdates();
    final generation = _watchGeneration;
    await stopping;
    if (cid == null || _activeUid != uid || generation != _watchGeneration)
      return;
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
                          'coupleId': cid,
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
    await _unreadNotificationsSubscription?.cancel();
    _preferenceSubscription = null;
    _activeUid = null;
    unreadCount.value = 0;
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
