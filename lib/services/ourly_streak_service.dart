import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OurlyStreak {
  const OurlyStreak({
    this.current = 0,
    this.longest = 0,
    this.lastCompletedDate,
    this.activeDates = const {},
    this.startedAt,
    this.restoresRemaining = 5,
    this.restoreMonth,
    this.restoreUsage = const {},
    this.pendingMissedDate,
    this.restoreExpiresAt,
    this.latestMilestone,
  });

  final int current, longest, restoresRemaining;
  final String? lastCompletedDate, restoreMonth, pendingMissedDate;
  final Map<String, String> activeDates;
  final Map<String, ({String month, int used})> restoreUsage;
  final DateTime? startedAt, restoreExpiresAt;
  final int? latestMilestone;

  factory OurlyStreak.fromData(Map<String, dynamic>? data) {
    final value = data ?? const <String, dynamic>{};
    final active = value['activeDates'];
    final usage = value['restoreUsage'];
    return OurlyStreak(
      current: (value['currentStreak'] as num?)?.toInt() ?? 0,
      longest: (value['longestStreak'] as num?)?.toInt() ?? 0,
      lastCompletedDate: value['lastCompletedDate'] as String?,
      activeDates: active is Map
          ? active.map((key, value) => MapEntry('$key', '$value'))
          : const {},
      startedAt: (value['streakStartedAt'] as Timestamp?)?.toDate(),
      restoresRemaining: (value['restoresRemaining'] as num?)?.toInt() ?? 5,
      restoreMonth: value['restoreMonth'] as String?,
      restoreUsage: usage is Map
          ? {
              for (final entry in usage.entries)
                if (entry.value is Map &&
                    entry.value['month'] is String &&
                    entry.value['used'] is num)
                  '${entry.key}': (
                    month: entry.value['month'] as String,
                    used: (entry.value['used'] as num).toInt(),
                  ),
            }
          : const {},
      pendingMissedDate: value['pendingMissedDate'] as String?,
      restoreExpiresAt: (value['pendingRestoreExpiresAt'] as Timestamp?)
          ?.toDate(),
      latestMilestone: (value['latestMilestone'] as num?)?.toInt(),
    );
  }

  bool activeToday(String uid, [DateTime? now]) =>
      activeDates[uid] == OurlyStreakService.dayKey(now ?? DateTime.now());

  int restoresRemainingFor(String uid, [DateTime? now]) {
    final month = OurlyStreakService.monthKey(now ?? DateTime.now());
    final usage = restoreUsage[uid];
    if (usage != null) {
      return (5 - (usage.month == month ? usage.used : 0)).clamp(0, 5);
    }
    return 5;
  }

  bool canRestoreFor(String uid, [DateTime? now]) =>
      pendingMissedDate != null &&
      restoresRemainingFor(uid, now) > 0 &&
      restoreExpiresAt?.isAfter(now ?? DateTime.now()) == true;

  bool get canRestore =>
      pendingMissedDate != null &&
      restoresRemaining > 0 &&
      restoreExpiresAt?.isAfter(DateTime.now()) == true;
}

class OurlyStreakService with WidgetsBindingObserver {
  OurlyStreakService._({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    Connectivity? connectivity,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _connectivity = connectivity ?? Connectivity();

  static final OurlyStreakService instance = OurlyStreakService._();

  factory OurlyStreakService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    Connectivity? connectivity,
  }) {
    if (firestore == null && auth == null && connectivity == null) {
      return instance;
    }
    return OurlyStreakService._(
      firestore: firestore,
      auth: auth,
      connectivity: connectivity,
    );
  }

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Future<void>? _initializing;
  bool _retrying = false, _initialized = false;

  String _pendingKey(String uid) => 'ourly.streak.pending.$uid';

  Stream<OurlyStreak> watch(String coupleId) {
    unawaited(_initialize());
    const safePath = 'couples/{coupleId}/streak/state';
    return _firestore
        .collection('couples')
        .doc(coupleId)
        .collection('streak')
        .doc('state')
        .snapshots()
        .handleError((Object error, StackTrace stackTrace) {
          if (error is FirebaseException) {
            debugPrint(
              '[OurlyStreak] operation=listen path=$safePath '
              'code=${error.code} plugin=${error.plugin}',
            );
          } else {
            debugPrint(
              '[OurlyStreak] operation=listen path=$safePath '
              'errorType=${error.runtimeType}',
            );
          }
        })
        .map((snapshot) => OurlyStreak.fromData(snapshot.data()));
  }

  Future<void> recordInteraction({
    required String coupleId,
    required String uid,
    required String kind,
    required String sourceId,
  }) async {
    if (_auth.currentUser?.uid != uid) {
      throw StateError('Sign in again before updating your streak.');
    }
    if (!const {'messages', 'notes', 'plans', 'memories'}.contains(kind) ||
        sourceId.isEmpty) {
      throw ArgumentError('The streak activity source is invalid.');
    }
    final interaction = <String, String>{
      'coupleId': coupleId,
      'uid': uid,
      'kind': kind,
      'sourceId': sourceId,
    };
    final preferences = await SharedPreferences.getInstance();
    final key = _pendingKey(uid);
    final pending = preferences.getStringList(key) ?? [];
    final encoded = jsonEncode(interaction);
    if (!pending.contains(encoded)) {
      pending.add(encoded);
      await preferences.setStringList(key, pending);
    }
    await _initialize();
    await _retryPending(uid);
  }

  Future<void> refreshCalendar(String coupleId) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    try {
      await _firestore.runTransaction((transaction) async {
        final coupleRef = _firestore.collection('couples').doc(coupleId);
        final stateRef = coupleRef.collection('streak').doc('state');
        final couple = await transaction.get(coupleRef);
        final snapshot = await transaction.get(stateRef);
        final members = _members(couple.data()?['memberIds']);
        if (!couple.exists || !members.contains(uid) || !snapshot.exists) {
          return;
        }
        final state = Map<String, dynamic>.from(snapshot.data()!);
        final maintained = _maintain(state, DateTime.now());
        if (!maintained.changed) return;
        transaction.set(stateRef, {
          ...maintained.state,
          'pendingMissedDate':
              maintained.state['pendingMissedDate'] ?? FieldValue.delete(),
          'pendingRestoreExpiresAt':
              maintained.state['pendingRestoreExpiresAt'] ??
              FieldValue.delete(),
          'calendarMaintenanceBy': uid,
          'calendarMaintenanceAt': FieldValue.serverTimestamp(),
          'streakUpdatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      });
    } on FirebaseException catch (error) {
      debugPrint(
        '[OurlyStreak] operation=calendar-maintenance '
        'code=${error.code} plugin=${error.plugin}',
      );
    }
  }

  Future<void> restore(String coupleId) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in before restoring a streak.');
    final now = DateTime.now();
    final today = dayKey(now);
    final month = monthKey(now);
    final coupleRef = _firestore.collection('couples').doc(coupleId);
    final stateRef = coupleRef.collection('streak').doc('state');

    await _firestore.runTransaction((transaction) async {
      final couple = await transaction.get(coupleRef);
      final snapshot = await transaction.get(stateRef);
      final members = _members(couple.data()?['memberIds']);
      if (!couple.exists || members.length != 2 || !members.contains(user.uid)) {
        throw StateError('This streak belongs to another couple.');
      }
      if (!snapshot.exists) {
        throw StateError('There is no streak to restore.');
      }
      final state = Map<String, dynamic>.from(snapshot.data()!);
      final missed = state['pendingMissedDate'];
      final expiry = state['pendingRestoreExpiresAt'];
      if (missed is! String || missed.isEmpty) {
        throw StateError('There is no missed day to restore.');
      }
      if (_stringList(state['restoredDates']).contains(missed)) {
        throw StateError('That missed day has already been restored.');
      }
      if (expiry is! Timestamp || !expiry.toDate().isAfter(now)) {
        throw StateError('The restore window has expired.');
      }
      final usage = _restoreUsage(state, user.uid, month);
      if (usage >= 5) {
        throw StateError('You have used all five restores this month.');
      }

      final active = _activeDates(state['activeDates']);
      final current = _intValue(state['currentStreak']);
      final longest = _intValue(state['longestStreak']);
      final nextUsage = Map<String, dynamic>.from(
        state['restoreUsage'] is Map
            ? state['restoreUsage'] as Map
            : const {},
      )..[user.uid] = {'month': month, 'used': usage + 1};
      var restoredStreak = current;
      var lastCompletedDate = missed;
      var milestone = _intValue(state['latestMilestone']);
      var celebrated = _intList(state['celebratedMilestones']);
      if (members.every((member) => active[member] == today)) {
        restoredStreak = current + 1;
        lastCompletedDate = today;
        final nextMilestone = _milestone(current, restoredStreak, celebrated);
        if (nextMilestone != null) {
          milestone = nextMilestone;
          celebrated = [...celebrated, nextMilestone];
        }
      }

      transaction.set(stateRef, {
        'currentStreak': restoredStreak,
        'longestStreak': restoredStreak > longest
            ? restoredStreak
            : longest,
        'lastCompletedDate': lastCompletedDate,
        'restoreUsage': nextUsage,
        'restoredDates': [
          ..._stringList(state['restoredDates']).where((date) => date != missed),
          missed,
        ],
        'pendingMissedDate': FieldValue.delete(),
        'pendingRestoreExpiresAt': FieldValue.delete(),
        'lastRestoreUid': user.uid,
        'lastRestoreMonth': month,
        'lastRestoreAt': FieldValue.serverTimestamp(),
        'latestMilestone': milestone,
        'celebratedMilestones': celebrated,
        'streakUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }

  Future<void> _initialize() {
    if (_initialized) return Future<void>.value();
    final current = _initializing;
    if (current != null) return current;
    final initialization = _initializeOnce();
    _initializing = initialization;
    return initialization.whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _initializeOnce() async {
    WidgetsBinding.instance.addObserver(this);
    _connectivitySubscription ??= _connectivity.onConnectivityChanged.listen(
      (_) => unawaited(_retryPending(_auth.currentUser?.uid)),
      onError: (Object error) =>
          debugPrint('[OurlyStreak] connectivity listener failed: $error'),
    );
    await _retryPending(_auth.currentUser?.uid);
    _initialized = true;
  }

  Future<void> _retryPending(String? uid) async {
    if (_retrying || uid == null) return;
    _retrying = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      final key = _pendingKey(uid);
      final pending = preferences.getStringList(key) ?? [];
      for (final encoded in pending.toList()) {
        final decoded = jsonDecode(encoded);
        if (decoded is! Map<String, dynamic>) {
          pending.remove(encoded);
          continue;
        }
        final interaction = decoded.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        );
        try {
          await _applyInteraction(interaction);
          pending.remove(encoded);
          await preferences.setStringList(key, pending);
        } on FirebaseException catch (error) {
          debugPrint(
            '[OurlyStreak] operation=record-interaction '
            'code=${error.code} plugin=${error.plugin}',
          );
          if (const {
            'permission-denied',
            'invalid-argument',
            'not-found',
          }.contains(error.code)) {
            pending.remove(encoded);
            await preferences.setStringList(key, pending);
            continue;
          }
          return;
        } on StateError catch (error) {
          debugPrint('[OurlyStreak] operation=record-interaction error=$error');
          pending.remove(encoded);
          await preferences.setStringList(key, pending);
        }
      }
    } finally {
      _retrying = false;
    }
  }

  Future<void> _applyInteraction(Map<String, String> interaction) async {
    final coupleId = interaction['coupleId']!;
    final uid = interaction['uid']!;
    final kind = interaction['kind']!;
    final sourceId = interaction['sourceId']!;
    final eventId = '${kind}_$sourceId';
    final coupleRef = _firestore.collection('couples').doc(coupleId);
    final stateRef = coupleRef.collection('streak').doc('state');
    final eventRef = coupleRef.collection('streakInteractions').doc(eventId);

    await _firestore.runTransaction((transaction) async {
      final couple = await transaction.get(coupleRef);
      final event = await transaction.get(eventRef);
      final snapshot = await transaction.get(stateRef);
      final members = _members(couple.data()?['memberIds']);
      if (!couple.exists || members.length != 2 || !members.contains(uid)) {
        throw StateError('This interaction is not from a paired member.');
      }
      if (event.exists) return;

      final source = await transaction.get(
        coupleRef.collection(kind).doc(sourceId),
      );
      final createdAt = source.data()?['createdAt'];
      if (!source.exists || createdAt is! Timestamp) {
        throw StateError('The qualifying activity is unavailable.');
      }
      final now = createdAt.toDate();
      final today = dayKey(now);
      final state = Map<String, dynamic>.from(snapshot.data() ?? const {});
      final maintained = _maintain(state, now);
      final next = maintained.state;
      final active = _activeDates(next['activeDates']);
      final last = next['lastCompletedDate'];
      final current = _intValue(next['currentStreak']);
      final longest = _intValue(next['longestStreak']);
      active[uid] = today;
      var nextStreak = current;
      var lastCompleted = last;
      var startedAt = next['streakStartedAt'];
      var milestone = _intValue(next['latestMilestone']);
      var celebrated = _intList(next['celebratedMilestones']);
      if (next['pendingMissedDate'] == null && last != today) {
        final consecutive =
            last is String && _dayNumber(today) - _dayNumber(last) == 1;
        nextStreak = consecutive ? current + 1 : 1;
        lastCompleted = today;
        if (nextStreak == 1) {
          startedAt = FieldValue.serverTimestamp();
        }
        final nextMilestone = _milestone(current, nextStreak, celebrated);
        if (nextMilestone != null) {
          milestone = nextMilestone;
          celebrated = [...celebrated, nextMilestone];
        }
      }
      final restoreUsage = _restoreUsageMap(next);
      final interactionState = <String, dynamic>{
        'currentStreak': nextStreak,
        'longestStreak': nextStreak > longest ? nextStreak : longest,
        'activeDates': active,
        'lastCompletedDate': lastCompleted,
        'streakStartedAt': startedAt,
        'latestMilestone': milestone,
        'celebratedMilestones': celebrated,
        'restoreUsage': restoreUsage,
        'calendarTimeZone': 'Asia/Manila',
        'partnerAActiveDate': active[members[0]],
        'partnerBActiveDate': active[members[1]],
        'lastInteractionUid': uid,
        'lastInteractionKind': kind,
        'lastInteractionSourceId': sourceId,
        'lastInteractionEventId': eventId,
        'lastInteractionDate': today,
        'lastInteractionAt': FieldValue.serverTimestamp(),
        'streakUpdatedAt': FieldValue.serverTimestamp(),
        if (maintained.changed) ...{
          'pendingMissedDate': next['pendingMissedDate'] ?? FieldValue.delete(),
          'pendingRestoreExpiresAt':
              next['pendingRestoreExpiresAt'] ?? FieldValue.delete(),
        },
      };
      transaction.set(eventRef, {
        'uid': uid,
        'kind': kind,
        'sourceId': sourceId,
        'createdAt': FieldValue.serverTimestamp(),
      });
      transaction.set(stateRef, interactionState, SetOptions(merge: true));
    });
  }

  _MaintenanceResult _maintain(
    Map<String, dynamic> rawState,
    DateTime now,
  ) {
    final state = Map<String, dynamic>.from(rawState);
    final today = dayKey(now);
    var changed = false;
    final expiry = state['pendingRestoreExpiresAt'];
    final expiresAt = expiry is Timestamp ? expiry.toDate() : null;
    if (state['pendingMissedDate'] is String &&
        expiresAt != null &&
        !expiresAt.isAfter(now)) {
      state['currentStreak'] = 0;
      state['lastCompletedDate'] = null;
      state.remove('pendingMissedDate');
      state.remove('pendingRestoreExpiresAt');
      changed = true;
    }
    final last = state['lastCompletedDate'];
    if (_intValue(state['currentStreak']) > 0 &&
        last is String &&
        last != today &&
        state['pendingMissedDate'] == null) {
      final gap = _dayNumber(today) - _dayNumber(last);
      if (gap == 2) {
        final missed = _addDays(last, 1);
        state['pendingMissedDate'] = missed;
        state['pendingRestoreExpiresAt'] = Timestamp.fromDate(
          DateTime.utc(
            int.parse(missed.substring(0, 4)),
            int.parse(missed.substring(5, 7)),
            int.parse(missed.substring(8, 10)) + 3,
          ).subtract(const Duration(hours: 8)),
        );
        changed = true;
      } else if (gap > 2) {
        state['currentStreak'] = 0;
        state['lastCompletedDate'] = null;
        changed = true;
      }
    }
    return _MaintenanceResult(state, changed);
  }

  Map<String, dynamic> _restoreUsageMap(Map<String, dynamic> state) {
    final usage = state['restoreUsage'];
    return Map<String, dynamic>.from(
      usage is Map ? usage : const <String, dynamic>{},
    );
  }

  int _restoreUsage(Map<String, dynamic> state, String uid, String month) {
    final usage = state['restoreUsage'];
    final userUsage = usage is Map ? usage[uid] : null;
    if (userUsage is Map && userUsage['month'] == month) {
      return _intValue(userUsage['used']).clamp(0, 5);
    }
    return 0;
  }

  static List<String> _members(Object? value) =>
      value is List ? value.whereType<String>().toList() : const [];

  static Map<String, String> _activeDates(Object? value) =>
      value is Map
          ? value.map((key, value) => MapEntry('$key', '$value'))
          : <String, String>{};

  static List<int> _intList(Object? value) => value is List
      ? value.whereType<num>().map((number) => number.toInt()).toList()
      : <int>[];

  static List<String> _stringList(Object? value) =>
      value is List ? value.whereType<String>().toList() : <String>[];

  static int _intValue(Object? value, {int fallback = 0}) =>
      value is num ? value.toInt() : fallback;

  static int? _milestone(int previous, int current, List<int> celebrated) {
    for (final value in const [3, 7, 14, 30, 50, 100, 365]) {
      if (previous < value && current >= value && !celebrated.contains(value)) {
        return value;
      }
    }
    return null;
  }

  static int _dayNumber(String key) {
    final parts = key.split('-').map(int.parse).toList();
    return DateTime.utc(parts[0], parts[1], parts[2])
            .millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
  }

  static String _addDays(String key, int days) {
    final parts = key.split('-').map(int.parse).toList();
    final date = DateTime.utc(parts[0], parts[1], parts[2] + days);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }

  static String dayKey(DateTime date) {
    final manila = date.toUtc().add(const Duration(hours: 8));
    String two(int value) => value.toString().padLeft(2, '0');
    return '${manila.year}-${two(manila.month)}-${two(manila.day)}';
  }

  static String monthKey(DateTime date) => dayKey(date).substring(0, 7);
}

class _MaintenanceResult {
  const _MaintenanceResult(this.state, this.changed);
  final Map<String, dynamic> state;
  final bool changed;
}
