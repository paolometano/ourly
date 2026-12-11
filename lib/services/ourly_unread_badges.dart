import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'ourly_notifications.dart';

class OurlyUnreadCounts {
  const OurlyUnreadCounts({
    this.chat = 0,
    this.plans = 0,
    this.notes = 0,
    this.memories = 0,
  });

  final int chat;
  final int plans;
  final int notes;
  final int memories;

  int forKind(String kind) => switch (kind) {
    'chat' => chat,
    'plans' => plans,
    'notes' => notes,
    'memories' => memories,
    _ => 0,
  };

  OurlyUnreadCounts copyWith({
    int? chat,
    int? plans,
    int? notes,
    int? memories,
  }) => OurlyUnreadCounts(
    chat: chat ?? this.chat,
    plans: plans ?? this.plans,
    notes: notes ?? this.notes,
    memories: memories ?? this.memories,
  );
}

class OurlyUnreadLogic {
  const OurlyUnreadLogic._();

  static bool isUnread({
    required Map<String, dynamic> data,
    required String kind,
    required String uid,
    required Timestamp cursor,
  }) {
    final author = kind == 'chat' ? data['senderId'] : data['authorId'];
    final changed = data[kind == 'chat' ? 'createdAt' : 'updatedAt'];
    return author is String &&
        author != uid &&
        changed is Timestamp &&
        changed.compareTo(cursor) > 0;
  }

  static bool shouldAdvance(Timestamp? current, Timestamp target) =>
      current == null || target.compareTo(current) > 0;
}

String? notificationKind(Object? type) => switch (type) {
  'chat' || 'message' || 'messages' => 'messages',
  'plan' || 'plans' => 'plans',
  'note' || 'notes' => 'notes',
  'memory' || 'memories' => 'memories',
  _ => null,
};

/// Per-user unread notification counts shared across the user's devices.
///
/// Keep this backed by the notification records used by the original bell.
/// They are created by the existing notification backend and are readable by
/// the deployed Build 7 rules, while the newer contentReads collection is not
/// available on devices until a rules deployment is approved.
class OurlyUnreadBadges {
  OurlyUnreadBadges._();
  static final instance = OurlyUnreadBadges._();

  static const kinds = ['messages', 'plans', 'notes', 'memories'];

  final counts = ValueNotifier(const OurlyUnreadCounts());
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  String? _uid;

  Future<void> start({required String uid, required String coupleId}) async {
    if (_uid == uid && _subscription != null) return;
    await stop();
    _uid = uid;
    _subscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .where('readAt', isNull: true)
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            _applyNotifications(snapshot);
          },
          onError: (Object error) {
            counts.value = const OurlyUnreadCounts();
            debugPrint('Ourly unread notification updates failed: $error');
          },
        );
  }

  void _applyNotifications(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) {
    int count(String type) => snapshot.docs
        .where((doc) => notificationKind(doc.data()['type']) == type)
        .length;
    counts.value = OurlyUnreadCounts(
      chat: count('messages'),
      plans: count('plans'),
      notes: count('notes'),
      memories: count('memories'),
    );
  }

  Future<void> markRead(String kind) async {
    final uid = _uid;
    if (uid == null) return;
    final type = kind == 'chat' ? 'messages' : kind;
    await OurlyNotifications.instance.markNotificationsReadForType(uid, type);
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _uid = null;
    counts.value = const OurlyUnreadCounts();
  }
}
