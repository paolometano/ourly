import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class QueuedChatMessage {
  const QueuedChatMessage({
    required this.id,
    required this.recipientUid,
    required this.text,
    required this.createdAt,
    required this.status,
    this.reply,
  });

  final String id;
  final String recipientUid;
  final String text;
  final DateTime createdAt;
  final String status;
  final Map<String, dynamic>? reply;

  QueuedChatMessage copyWith({String? status}) => QueuedChatMessage(
    id: id,
    recipientUid: recipientUid,
    text: text,
    createdAt: createdAt,
    status: status ?? this.status,
    reply: reply,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'recipientUid': recipientUid,
    'text': text,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'status': status,
    if (reply != null) 'reply': reply,
  };

  factory QueuedChatMessage.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final recipientUid = json['recipientUid'];
    final text = json['text'];
    final createdAt = json['createdAt'];
    final status = json['status'];
    final reply = json['reply'];
    if (id is! String ||
        id.isEmpty ||
        recipientUid is! String ||
        recipientUid.isEmpty ||
        text is! String ||
        text.length > 5000 ||
        createdAt is! String ||
        status is! String ||
        !['queued', 'failed'].contains(status) ||
        (reply != null && reply is! Map)) {
      throw const FormatException('Invalid encrypted chat queue entry.');
    }
    final timestamp = DateTime.tryParse(createdAt);
    if (timestamp == null) {
      throw const FormatException('Invalid queued message timestamp.');
    }
    return QueuedChatMessage(
      id: id,
      recipientUid: recipientUid,
      text: text,
      createdAt: timestamp,
      status: status,
      reply: reply == null ? null : Map<String, dynamic>.from(reply as Map),
    );
  }
}

abstract interface class OurlyChatOutboxStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _SecureChatOutboxStorage implements OurlyChatOutboxStorage {
  const _SecureChatOutboxStorage();
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class OurlyChatOutbox {
  OurlyChatOutbox({OurlyChatOutboxStorage? storage})
    : _storage = storage ?? const _SecureChatOutboxStorage();

  static final instance = OurlyChatOutbox();
  final OurlyChatOutboxStorage _storage;
  Future<void> _pendingMutation = Future.value();
  static const maxQueuedMessages = 100;
  static const maxMessageLength = 5000;

  String _key(String uid, String coupleId) {
    if (uid.isEmpty || coupleId.isEmpty) {
      throw ArgumentError('A user and conversation are required.');
    }
    return 'ourly.chat.outbox.$uid.$coupleId';
  }

  Future<List<QueuedChatMessage>> load(String uid, String coupleId) async {
    final value = await _storage.read(_key(uid, coupleId));
    if (value == null || value.isEmpty) return [];
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      throw const FormatException('Invalid encrypted chat queue.');
    }
    return decoded.map((entry) {
      if (entry is! Map) {
        throw const FormatException('Invalid encrypted chat queue entry.');
      }
      return QueuedChatMessage.fromJson(Map<String, dynamic>.from(entry));
    }).toList();
  }

  Future<void> enqueue(
    String uid,
    String coupleId,
    QueuedChatMessage message,
  ) => _serialize(() async {
    if (message.text.trim().isEmpty ||
        message.text.length > maxMessageLength ||
        message.status != 'queued') {
      throw ArgumentError('Only valid text messages can be queued.');
    }
    final messages = await load(uid, coupleId);
    if (messages.any((queued) => queued.id == message.id)) return;
    if (messages.length >= maxQueuedMessages) {
      throw StateError('The offline message queue is full.');
    }
    await _save(uid, coupleId, [...messages, message]);
  });

  Future<void> setFailed(String uid, String coupleId, String id) =>
      _serialize(() async {
        final messages = await load(uid, coupleId);
        await _save(
          uid,
          coupleId,
          messages
              .map(
                (message) => message.id == id
                    ? message.copyWith(status: 'failed')
                    : message,
              )
              .toList(),
        );
      });

  Future<void> retry(String uid, String coupleId, String id) =>
      _serialize(() async {
        final messages = await load(uid, coupleId);
        await _save(
          uid,
          coupleId,
          messages
              .map(
                (message) => message.id == id
                    ? message.copyWith(status: 'queued')
                    : message,
              )
              .toList(),
        );
      });

  Future<void> remove(String uid, String coupleId, String id) =>
      _serialize(() async {
        final messages = await load(uid, coupleId);
        await _save(
          uid,
          coupleId,
          messages.where((message) => message.id != id).toList(),
        );
      });

  Future<void> clear(String uid, String coupleId) =>
      _serialize(() => _storage.delete(_key(uid, coupleId)));

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _pendingMutation.then((_) => operation());
    _pendingMutation = result.then<void>((_) {}, onError: (_, _) {});
    return result;
  }

  Future<void> _save(
    String uid,
    String coupleId,
    List<QueuedChatMessage> messages,
  ) async {
    final key = _key(uid, coupleId);
    if (messages.isEmpty) {
      await _storage.delete(key);
    } else {
      await _storage.write(
        key,
        jsonEncode(messages.map((message) => message.toJson()).toList()),
      );
    }
  }
}
