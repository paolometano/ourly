import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_watch_together.dart';

void main() {
  test(
    'reaction writes stay throttled while retaining a bounded recent queue',
    () async {
      expect(
        ourlyWatchReactionWriteInterval,
        greaterThan(ourlyWatchReactionCooldown),
      );

      final firstWrite = Completer<void>();
      final lastWrite = Completer<void>();
      final sent = <String>[];
      final queue = OurlyWatchReactionQueue(
        minimumInterval: const Duration(milliseconds: 20),
        send: (id, _) async {
          sent.add(id);
          if (id == 'first') await firstWrite.future;
          if (id == 'fourth') lastWrite.complete();
        },
        onError: (error, _) => fail('Unexpected reaction write error: $error'),
      );
      addTearDown(queue.dispose);

      queue.enqueue(reactionId: 'first', emoji: '❤️');
      queue.enqueue(reactionId: 'second', emoji: '😂');
      queue.enqueue(reactionId: 'third', emoji: '👏');
      queue.enqueue(reactionId: 'fourth', emoji: '😍');

      expect(sent, ['first']);
      firstWrite.complete();
      await lastWrite.future.timeout(const Duration(seconds: 1));
      expect(sent, [
        'first',
        'third',
        'fourth',
      ], reason: 'a burst should retain only its newest pending reactions');
    },
  );

  test(
    'reaction write errors are reported without stopping later sends',
    () async {
      final sent = <String>[];
      final errors = <Object>[];
      final nextWrite = Completer<void>();
      final queue = OurlyWatchReactionQueue(
        minimumInterval: const Duration(milliseconds: 10),
        send: (id, _) async {
          sent.add(id);
          if (id == 'failing') throw StateError('offline');
          nextWrite.complete();
        },
        onError: (error, _) => errors.add(error),
      );
      addTearDown(queue.dispose);

      queue.enqueue(reactionId: 'failing', emoji: '❤️');
      queue.enqueue(reactionId: 'next', emoji: '😂');
      await nextWrite.future.timeout(const Duration(seconds: 1));

      expect(errors, hasLength(1));
      expect(sent, ['failing', 'next']);
    },
  );

  test('accepts YouTube IDs and supported URL forms only', () {
    expect(parseYoutubeVideoId('dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(
      parseYoutubeVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(
      parseYoutubeVideoId('https://youtu.be/dQw4w9WgXcQ?t=12'),
      'dQw4w9WgXcQ',
    );
    expect(
      parseYoutubeVideoId('https://youtube.com/shorts/dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(parseYoutubeVideoId('https://example.com/dQw4w9WgXcQ'), isNull);
    expect(parseYoutubeVideoId('not a video'), isNull);
  });

  test('late join projects playing position using server update time', () {
    final updated = DateTime.utc(2026, 10, 23, 12);
    final session = OurlyWatchSession(
      videoId: 'dQw4w9WgXcQ',
      playing: true,
      position: const Duration(seconds: 30),
      revision: 7,
      updatedAt: updated,
      updatedBy: 'alice',
    );
    expect(
      session.projectedPosition(updated.add(const Duration(seconds: 4))),
      const Duration(seconds: 34),
    );
  });

  test('paused sessions do not accumulate latency', () {
    final updated = DateTime.utc(2026, 10, 23, 12);
    final session = OurlyWatchSession(
      videoId: 'dQw4w9WgXcQ',
      playing: false,
      position: const Duration(seconds: 30),
      revision: 8,
      updatedAt: updated,
      updatedBy: 'bob',
    );
    expect(
      session.projectedPosition(updated.add(const Duration(minutes: 2))),
      const Duration(seconds: 30),
    );
  });

  test('higher committed revision wins simultaneous controls', () {
    final remote = OurlyWatchSession(
      videoId: 'dQw4w9WgXcQ',
      playing: true,
      position: Duration.zero,
      revision: 11,
      updatedAt: DateTime.utc(2026),
      updatedBy: 'bob',
    );
    expect(
      OurlyWatchSyncPolicy.shouldApplyRemote(
        appliedRevision: 10,
        remote: remote,
      ),
      isTrue,
    );
    expect(
      OurlyWatchSyncPolicy.shouldApplyRemote(
        appliedRevision: 11,
        remote: remote,
      ),
      isFalse,
      reason: 'the same snapshot cannot cause a synchronization feedback loop',
    );
  });

  test('drift correction ignores jitter and corrects meaningful drift', () {
    expect(
      OurlyWatchSyncPolicy.shouldCorrectDrift(
        const Duration(seconds: 10),
        const Duration(seconds: 12),
      ),
      isFalse,
    );
    expect(
      OurlyWatchSyncPolicy.shouldCorrectDrift(
        const Duration(seconds: 10),
        const Duration(seconds: 13),
      ),
      isTrue,
    );
  });
}
