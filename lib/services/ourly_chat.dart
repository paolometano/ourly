import 'package:cloud_firestore/cloud_firestore.dart';

class OurlyChatLink {
  const OurlyChatLink(this.url, this.start, this.end);
  final String url;
  final int start;
  final int end;
}

/// Backwards-compatible previews for historical messages and reply snapshots.
class OurlyChat {
  static const reactions = ['❤️', '😂', '😮', '😢', '👍'];
  static const maxPinnedMessages = 50;
  static const searchScanLimit = 500;
  static const mediaScanLimit = 150;
  static final _urlPattern = RegExp(
    r'https?://[^\s<>"\]\[]+',
    caseSensitive: false,
  );

  static List<OurlyChatLink> linksIn(String text) {
    final links = <OurlyChatLink>[];
    for (final match in _urlPattern.allMatches(text)) {
      var url = match.group(0)!;
      while (url.isNotEmpty &&
          '.,!?;:)'.contains(url.substring(url.length - 1))) {
        url = url.substring(0, url.length - 1);
      }
      if (url.isEmpty) continue;
      links.add(OurlyChatLink(url, match.start, match.start + url.length));
    }
    return links;
  }

  static Map<String, dynamic> updateReaction(
    Map<dynamic, dynamic>? current,
    String uid,
    String? emoji,
  ) {
    final next = <String, dynamic>{
      if (current != null)
        for (final entry in current.entries)
          if (entry.key is String) (entry.key as String): entry.value,
    };
    if (emoji == null || next[uid] == emoji) {
      next.remove(uid);
    } else if (reactions.contains(emoji)) {
      next[uid] = emoji;
    }
    return next;
  }

  static Map<String, int> reactionCounts(Map<dynamic, dynamic>? values) {
    final counts = <String, int>{};
    if (values == null) return counts;
    for (final value in values.values) {
      if (value is String && reactions.contains(value)) {
        counts.update(value, (total) => total + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  static bool canPin(int currentPinCount) =>
      currentPinCount < maxPinnedMessages;

  static bool matchesSearch(Map<String, dynamic> message, String query) {
    final text = message['text'];
    return query.trim().isNotEmpty &&
        text is String &&
        text.toLowerCase().contains(query.trim().toLowerCase());
  }

  static List<(String, bool)> searchHighlightSegments(
    String text,
    String query,
  ) {
    final phrase = query.trim();
    final start = phrase.isEmpty
        ? -1
        : text.toLowerCase().indexOf(phrase.toLowerCase());
    if (start < 0) return [(text, false)];
    final end = start + phrase.length;
    return [
      if (start > 0) (text.substring(0, start), false),
      (text.substring(start, end), true),
      if (end < text.length) (text.substring(end), false),
    ];
  }

  static String? mediaCategory(Map<String, dynamic> message) =>
      switch (message['type']) {
        'image' => 'Photos',
        'video' => 'Videos',
        'audio' => 'Voice Messages',
        _ => null,
      };

  static String? mediaThumbnailUrl(String url, String type) {
    if (type == 'image' && url.contains('/image/upload/')) {
      return url.replaceFirst(
        '/image/upload/',
        '/image/upload/w_240,h_160,c_fill/',
      );
    }
    if (type == 'video' && url.contains('/video/upload/')) {
      return url
          .replaceFirst(
            '/video/upload/',
            '/video/upload/so_0,w_240,h_160,c_fill,f_jpg/',
          )
          .replaceFirst(
            RegExp(r'\.(mp4|mov|webm)(\?.*)?$', caseSensitive: false),
            '.jpg',
          );
    }
    return null;
  }

  static String? deliveryStatus({
    required String senderUid,
    required String currentUid,
    required String recipientUid,
    required String? receiptUid,
    required bool pending,
    required bool failed,
    required String messageId,
    required Timestamp? messageAt,
    required String? readMessageId,
    required Timestamp? readAt,
  }) {
    if (senderUid != currentUid) return null;
    if (failed) return 'Failed';
    if (pending) return 'Sending';
    if (recipientUid == currentUid ||
        receiptUid != recipientUid ||
        messageAt == null ||
        readMessageId == null ||
        readAt == null) {
      return 'Sent';
    }
    if (readPositionIsAtOrAfter(
      readAt: readAt,
      readMessageId: readMessageId,
      messageAt: messageAt,
      messageId: messageId,
    )) {
      return 'Seen';
    }
    return 'Sent';
  }

  static bool readPositionIsAtOrAfter({
    required Timestamp? readAt,
    required String? readMessageId,
    required Timestamp? messageAt,
    required String messageId,
  }) {
    if (readAt == null ||
        readMessageId == null ||
        messageAt == null ||
        messageId.isEmpty) {
      return false;
    }
    final timestampOrder = readAt.compareTo(messageAt);
    if (timestampOrder != 0) return timestampOrder > 0;
    return readMessageId.compareTo(messageId) >= 0;
  }

  static String? partnerUid(Iterable<String> memberIds, String currentUid) {
    final members = memberIds.toSet();
    if (members.length != 2 || !members.contains(currentUid)) return null;
    return members.firstWhere((uid) => uid != currentUid);
  }

  static String preview(Map<String, dynamic> data, {bool hidden = false}) {
    if (hidden) return 'Message unavailable';
    if (data['deletedForEveryone'] == true) return 'This message was deleted';
    final text = data['text'];
    if (text is String && text.trim().isNotEmpty) {
      return String.fromCharCodes(text.runes.take(160));
    }
    return switch (data['type']) {
      'image' => 'Photo',
      'audio' => 'Voice message',
      'video' => 'Video',
      _ => 'Message unavailable',
    };
  }

  static bool unread(
    Map<String, dynamic>? latest,
    String uid,
    Timestamp? read,
  ) {
    final time = latest?['createdAt'];
    return latest != null &&
        latest['senderId'] != uid &&
        time is Timestamp &&
        (read == null || time.compareTo(read) > 0);
  }

  static Map<String, dynamic> reply(
    String id,
    Map<String, dynamic> data,
    String name,
  ) => {
    'messageId': id,
    'senderId': data['senderId'],
    'senderName': String.fromCharCodes(name.runes.take(60)),
    'type': data['type'] ?? 'text',
    'preview': preview(data),
  };
}
