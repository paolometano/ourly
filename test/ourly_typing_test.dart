import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_typing.dart';

void main() {
  final now = DateTime.utc(2026, 10, 27, 12);

  test('typing start and stop documents never contain draft text', () {
    final start = OurlyTyping.document(
      uid: 'alice',
      isTyping: true,
      updatedAt: Timestamp.fromDate(now),
    );
    final stop = OurlyTyping.document(
      uid: 'alice',
      isTyping: false,
      updatedAt: Timestamp.fromDate(now),
    );

    expect(start, containsPair('uid', 'alice'));
    expect(start, containsPair('isTyping', true));
    expect(stop, containsPair('isTyping', false));
    expect(start.containsKey('text'), isFalse);
    expect(stop.containsKey('text'), isFalse);
  });

  test('partner typing is visible only for the paired UID', () {
    final data = OurlyTyping.document(
      uid: 'partner',
      isTyping: true,
      updatedAt: Timestamp.fromDate(now),
    );

    expect(
      OurlyTyping.isActive(data: data, partnerUid: 'partner', now: now),
      isTrue,
    );
    expect(
      OurlyTyping.isActive(data: data, partnerUid: 'stranger', now: now),
      isFalse,
    );
  });

  test('typing expires after five seconds', () {
    final data = OurlyTyping.document(
      uid: 'partner',
      isTyping: true,
      updatedAt: Timestamp.fromDate(now),
    );

    expect(
      OurlyTyping.isActive(
        data: data,
        partnerUid: 'partner',
        now: now.add(const Duration(seconds: 4, milliseconds: 999)),
      ),
      isTrue,
    );
    expect(
      OurlyTyping.isActive(
        data: data,
        partnerUid: 'partner',
        now: now.add(const Duration(seconds: 5)),
      ),
      isFalse,
    );
    expect(
      OurlyTyping.remaining(
        updatedAt: Timestamp.fromDate(now),
        now: now.add(const Duration(seconds: 5)),
      ),
      isNull,
    );
  });
}
