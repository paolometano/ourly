import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:our_app/services/ourly_unread_badges.dart';

void main() {
  test('unread counts expose destination values and cap formatting input', () {
    const counts = OurlyUnreadCounts(
      chat: 3,
      plans: 2,
      notes: 1,
      memories: 104,
    );
    expect(counts.forKind('chat'), 3);
    expect(counts.forKind('plans'), 2);
    expect(counts.forKind('notes'), 1);
    expect(counts.forKind('memories'), 104);
    expect(counts.forKind('home'), 0);
  });

  test('first-use baseline excludes history but includes later activity', () {
    final baseline = Timestamp(100, 0);
    expect(
      OurlyUnreadLogic.isUnread(
        data: {'senderId': 'partner', 'createdAt': Timestamp(100, 0)},
        kind: 'chat',
        uid: 'me',
        cursor: baseline,
      ),
      isFalse,
    );
    expect(
      OurlyUnreadLogic.isUnread(
        data: {'senderId': 'partner', 'createdAt': Timestamp(101, 0)},
        kind: 'chat',
        uid: 'me',
        cursor: baseline,
      ),
      isTrue,
    );
  });

  test('own activity never increases a badge', () {
    expect(
      OurlyUnreadLogic.isUnread(
        data: {'senderId': 'me', 'createdAt': Timestamp(101, 0)},
        kind: 'chat',
        uid: 'me',
        cursor: Timestamp(100, 0),
      ),
      isFalse,
    );
    expect(
      OurlyUnreadLogic.isUnread(
        data: {'authorId': 'me', 'updatedAt': Timestamp(101, 0)},
        kind: 'plans',
        uid: 'me',
        cursor: Timestamp(100, 0),
      ),
      isFalse,
    );
  });

  test('valid cursors never move backwards', () {
    expect(
      OurlyUnreadLogic.shouldAdvance(Timestamp(100, 0), Timestamp(99, 0)),
      isFalse,
    );
    expect(
      OurlyUnreadLogic.shouldAdvance(Timestamp(100, 0), Timestamp(100, 0)),
      isFalse,
    );
    expect(
      OurlyUnreadLogic.shouldAdvance(Timestamp(100, 0), Timestamp(101, 0)),
      isTrue,
    );
    expect(OurlyUnreadLogic.shouldAdvance(null, Timestamp(101, 0)), isTrue);
  });

  test('notification aliases map to their navigation sections', () {
    expect(notificationKind('chat'), 'messages');
    expect(notificationKind('messages'), 'messages');
    expect(notificationKind('plan'), 'plans');
    expect(notificationKind('note'), 'notes');
    expect(notificationKind('memory'), 'memories');
    expect(notificationKind('unknown'), isNull);
  });
}
