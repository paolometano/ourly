import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_chat_outbox.dart';

class _MemoryOutboxStorage implements OurlyChatOutboxStorage {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  test(
    'outbox is scoped by user and couple and uses stable message IDs',
    () async {
      final storage = _MemoryOutboxStorage();
      final outbox = OurlyChatOutbox(storage: storage);
      final message = QueuedChatMessage(
        id: 'stable-id',
        recipientUid: 'bob',
        text: 'Offline message',
        createdAt: DateTime.utc(2026),
        status: 'queued',
      );

      await outbox.enqueue('alice', 'couple-a', message);
      await outbox.enqueue('alice', 'couple-a', message);
      final loaded = await outbox.load('alice', 'couple-a');
      expect(loaded, hasLength(1));
      expect(loaded.single.id, message.id);
      expect(loaded.single.text, message.text);
      expect(loaded.single.createdAt, message.createdAt);
      expect(await outbox.load('bob', 'couple-a'), isEmpty);
      expect(await outbox.load('alice', 'couple-b'), isEmpty);

      await outbox.setFailed('alice', 'couple-a', 'stable-id');
      expect((await outbox.load('alice', 'couple-a')).single.status, 'failed');
      await outbox.retry('alice', 'couple-a', 'stable-id');
      expect((await outbox.load('alice', 'couple-a')).single.status, 'queued');
      await outbox.remove('alice', 'couple-a', 'stable-id');
      expect(await outbox.load('alice', 'couple-a'), isEmpty);
    },
  );

  test('outbox rejects malformed entries and oversized content', () async {
    final storage = _MemoryOutboxStorage();
    final outbox = OurlyChatOutbox(storage: storage);
    await storage.write('ourly.chat.outbox.alice.couple-a', '{bad json');
    expect(() => outbox.load('alice', 'couple-a'), throwsFormatException);
    await expectLater(
      outbox.enqueue(
        'alice',
        'couple-a',
        QueuedChatMessage(
          id: 'too-long',
          recipientUid: 'bob',
          text: 'x' * 5001,
          createdAt: DateTime.now(),
          status: 'queued',
        ),
      ),
      throwsArgumentError,
    );
  });

  test('concurrent enqueues cannot lose outgoing messages', () async {
    final storage = _MemoryOutboxStorage();
    final outbox = OurlyChatOutbox(storage: storage);
    await Future.wait([
      for (var index = 0; index < 20; index++)
        outbox.enqueue(
          'alice',
          'couple-a',
          QueuedChatMessage(
            id: 'message-$index',
            recipientUid: 'bob',
            text: 'Message $index',
            createdAt: DateTime.utc(2026, 1, 1, 0, 0, index),
            status: 'queued',
          ),
        ),
    ]);

    final loaded = await outbox.load('alice', 'couple-a');
    expect(loaded, hasLength(20));
    expect(loaded.map((message) => message.id).toSet(), hasLength(20));
  });
}
