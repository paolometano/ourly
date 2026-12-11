import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_swipe_reply.dart';

void main() {
  testWidgets('reply activates only past threshold in the allowed direction', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: OurlySwipeReply(
              key: const ValueKey('reply-swipe'),
              replyOnRightSwipe: true,
              onReply: () => replies++,
              child: const SizedBox(width: 180, height: 64),
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byKey(const ValueKey('reply-swipe')),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    expect(replies, 0);

    await tester.drag(
      find.byKey(const ValueKey('reply-swipe')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    expect(replies, 0);

    await tester.drag(
      find.byKey(const ValueKey('reply-swipe')),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    expect(replies, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sent messages reply when swiped left', (tester) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: OurlySwipeReply(
              replyOnRightSwipe: false,
              onReply: () => replies++,
              child: const SizedBox(width: 180, height: 64),
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.byType(OurlySwipeReply), const Offset(-90, 0));
    await tester.pumpAndSettle();

    expect(replies, 1);
    expect(tester.takeException(), isNull);
  });
}
