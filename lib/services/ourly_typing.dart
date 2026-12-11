import 'package:cloud_firestore/cloud_firestore.dart';

class OurlyTyping {
  const OurlyTyping._();

  static const timeout = Duration(seconds: 5);
  static const heartbeat = Duration(seconds: 2);

  static Map<String, dynamic> document({
    required String uid,
    required bool isTyping,
    required Object updatedAt,
  }) => {
    'uid': uid,
    'isTyping': isTyping,
    'updatedAt': updatedAt,
  };

  static bool isActive({
    required Map<String, dynamic>? data,
    required String partnerUid,
    DateTime? now,
  }) {
    final timestamp = data?['updatedAt'];
    if (data?['uid'] != partnerUid ||
        data?['isTyping'] != true ||
        timestamp is! Timestamp) {
      return false;
    }
    return (now ?? DateTime.now()).difference(timestamp.toDate()) < timeout;
  }

  static Duration? remaining({
    required Timestamp updatedAt,
    DateTime? now,
  }) {
    final remaining = timeout - (now ?? DateTime.now()).difference(updatedAt.toDate());
    return remaining <= Duration.zero ? null : remaining;
  }
}
