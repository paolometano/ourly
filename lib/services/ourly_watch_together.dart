import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

const ourlyWatchDriftThreshold = Duration(milliseconds: 2500);
const ourlyWatchReactionCooldown = Duration(seconds: 2);
const ourlyWatchReactionWriteInterval = Duration(milliseconds: 2250);
const ourlyWatchMaxPendingReactions = 2;

String _watchFailureCode(Object error) =>
    error is FirebaseException ? error.code : error.runtimeType.toString();

String? parseYoutubeVideoId(String input) {
  final value = input.trim();
  if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(value)) return value;
  final uri = Uri.tryParse(value);
  if (uri == null || !['http', 'https'].contains(uri.scheme)) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  String? candidate;
  if (host == 'youtu.be') {
    candidate = uri.pathSegments.firstOrNull;
  } else if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
    candidate = uri.queryParameters['v'];
    if (candidate == null &&
        uri.pathSegments.length >= 2 &&
        ['embed', 'shorts', 'live'].contains(uri.pathSegments.first)) {
      candidate = uri.pathSegments[1];
    }
  }
  return candidate != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(candidate)
      ? candidate
      : null;
}

class OurlyWatchSession {
  const OurlyWatchSession({
    required this.videoId,
    required this.playing,
    required this.position,
    required this.revision,
    required this.updatedAt,
    required this.updatedBy,
  });

  final String videoId;
  final bool playing;
  final Duration position;
  final int revision;
  final DateTime updatedAt;
  final String updatedBy;

  factory OurlyWatchSession.fromData(Map<String, dynamic> data) {
    return OurlyWatchSession(
      videoId: data['videoId'] as String? ?? '',
      playing: data['playing'] as bool? ?? false,
      position: Duration(milliseconds: data['positionMs'] as int? ?? 0),
      revision: data['revision'] as int? ?? 0,
      updatedAt: (data['updatedAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      updatedBy: data['updatedBy'] as String? ?? '',
    );
  }

  Duration projectedPosition(DateTime now) {
    if (!playing || now.isBefore(updatedAt)) return position;
    return position + now.difference(updatedAt);
  }
}

class OurlyWatchSyncPolicy {
  static bool shouldApplyRemote({
    required int appliedRevision,
    required OurlyWatchSession remote,
  }) => remote.revision > appliedRevision;

  static bool shouldCorrectDrift(Duration local, Duration target) =>
      (local - target).abs() >= ourlyWatchDriftThreshold;
}

class OurlyWatchRepository {
  OurlyWatchRepository({
    required this.coupleId,
    required this.uid,
    FirebaseFirestore? firestore,
  }) : _db = firestore ?? FirebaseFirestore.instance;

  final String coupleId;
  final String uid;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _state =>
      _db.collection('couples').doc(coupleId).collection('watch').doc('state');

  CollectionReference<Map<String, dynamic>> _collection(String name) =>
      _db.collection('couples').doc(coupleId).collection(name);

  Stream<OurlyWatchSession?> watchSession() => _state.snapshots().map(
    (snapshot) =>
        snapshot.exists ? OurlyWatchSession.fromData(snapshot.data()!) : null,
  );

  Stream<QuerySnapshot<Map<String, dynamic>>> watchList() =>
      _collection('watchlist')
          .orderBy('addedAt', descending: true)
          .limit(50)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> messages() =>
      _collection('watchMessages')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> reactions() =>
      _collection('watchReactions')
          .orderBy('createdAt', descending: true)
          .limit(20)
          .snapshots()
          .handleError((Object error, StackTrace stackTrace) {
            debugPrint(
              'Ourly Watch Together reaction stream failed '
              '(${_watchFailureCode(error)}).',
            );
            Error.throwWithStackTrace(error, stackTrace);
          });

  Stream<QuerySnapshot<Map<String, dynamic>>> presence() =>
      _collection('watchPresence').snapshots();

  Stream<List<String>> members() => _db
      .collection('couples')
      .doc(coupleId)
      .snapshots()
      .map(
        (snapshot) => List<String>.from(
          snapshot.data()?['memberIds'] as List<dynamic>? ?? const [],
        ),
      );

  Future<void> setPlayback({
    required String videoId,
    required bool playing,
    required Duration position,
  }) async {
    await _db.runTransaction((transaction) async {
      final current = await transaction.get(_state);
      final revision = (current.data()?['revision'] as int? ?? 0) + 1;
      transaction.set(_state, {
        'videoId': videoId,
        'playing': playing,
        'positionMs': position.inMilliseconds.clamp(0, 86400000),
        'revision': revision,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': uid,
      });
    });
  }

  Future<void> addVideo(String input, {String? title}) async {
    final videoId = parseYoutubeVideoId(input);
    if (videoId == null)
      throw const FormatException('Invalid YouTube link or video ID.');
    await _collection('watchlist').doc(videoId).set({
      'videoId': videoId,
      'title': (title ?? '').trim(),
      'addedBy': uid,
      'addedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> removeVideo(String videoId) =>
      _collection('watchlist').doc(videoId).delete();

  Future<void> sendMessage(String text) async {
    final value = text.trim();
    if (value.isEmpty || value.length > 300) {
      throw const FormatException('Room messages must be 1–300 characters.');
    }
    final batch = _db.batch();
    batch.set(_collection('watchMessages').doc(), {
      'text': value,
      'senderId': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(_collection('watchPresence').doc(uid), {
      'uid': uid,
      'connected': true,
      'updatedAt': FieldValue.serverTimestamp(),
      'lastMessageAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await batch.commit();
  }

  String newReactionId() => _collection('watchReactions').doc().id;

  Future<void> sendReaction(String emoji, {required String reactionId}) async {
    if (!const ['❤️', '😂', '😍', '😮', '👏'].contains(emoji)) {
      throw const FormatException('Unsupported Watch Together reaction.');
    }
    final batch = _db.batch();
    batch.set(_collection('watchReactions').doc(reactionId), {
      'emoji': emoji,
      'senderId': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(_collection('watchPresence').doc(uid), {
      'uid': uid,
      'connected': true,
      'updatedAt': FieldValue.serverTimestamp(),
      'lastReactionAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await batch.commit();
  }

  Future<void> setPresence(bool connected) => _collection('watchPresence')
      .doc(uid)
      .set({
        'uid': uid,
        'connected': connected,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
}

class OurlyWatchReactionQueue {
  OurlyWatchReactionQueue({
    required this._send,
    required this._onError,
    this.minimumInterval = ourlyWatchReactionWriteInterval,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<void> Function(String reactionId, String emoji) _send;
  final void Function(Object error, StackTrace stackTrace) _onError;
  final Duration minimumInterval;
  final DateTime Function() _clock;
  Timer? _timer;
  final List<({String reactionId, String emoji})> _pending = [];
  DateTime? _lastCompletedAt;
  bool _sending = false;
  bool _disposed = false;

  void enqueue({required String reactionId, required String emoji}) {
    if (_disposed) return;
    if (_pending.length == ourlyWatchMaxPendingReactions) {
      _pending.removeAt(0);
    }
    _pending.add((reactionId: reactionId, emoji: emoji));
    _timer?.cancel();
    _schedule();
  }

  void _schedule() {
    if (_disposed || _sending || _pending.isEmpty) return;
    final nextAllowedAt = _lastCompletedAt?.add(minimumInterval);
    final now = _clock();
    if (nextAllowedAt != null && nextAllowedAt.isAfter(now)) {
      _timer = Timer(nextAllowedAt.difference(now), _schedule);
      return;
    }
    _timer = null;
    _sending = true;
    unawaited(_sendPending());
  }

  Future<void> _sendPending() async {
    final pending = _pending.removeAt(0);
    try {
      await _send(pending.reactionId, pending.emoji);
    } catch (error, stackTrace) {
      _onError(error, stackTrace);
    } finally {
      _lastCompletedAt = _clock();
      _sending = false;
      _schedule();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _pending.clear();
  }
}
