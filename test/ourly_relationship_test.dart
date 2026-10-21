import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_relationship.dart';

void main() {
  test('anniversary example counts calendar days in the Philippines', () {
    expect(
      OurlyRelationship.daysTogether(
        DateTime(2025, 10, 2),
        now: DateTime.parse('2026-10-20T16:00:00Z'),
      ),
      384,
    );
    expect(
      OurlyRelationship.daysTogether(
        DateTime(2025, 10, 2),
        now: DateTime.parse('2026-10-20T15:59:59Z'),
      ),
      383,
    );
  });

  test('day count ignores time of day and phone timezone', () {
    final start = DateTime.utc(2026, 10, 20);
    expect(
      OurlyRelationship.daysTogether(
        start,
        now: DateTime.parse('2026-10-21T23:59:00+08:00'),
      ),
      1,
    );
    expect(
      OurlyRelationship.daysTogether(
        start,
        now: DateTime.parse('2026-10-21T00:01:00+08:00'),
      ),
      1,
    );
    expect(
      OurlyRelationship.daysTogether(
        DateTime(2027),
        now: DateTime.utc(2026, 10, 21),
      ),
      0,
    );
  });

  test('stored anniversary round trips without using account creation', () {
    final day = DateTime(2025, 10, 2);
    final timestamp = OurlyRelationship.timestampForDay(day);
    expect(timestamp.toDate().toUtc(), DateTime.utc(2025, 10, 1, 16));
    expect(
      OurlyRelationship.startDay({'relationshipStartDate': timestamp}),
      DateTime.utc(2025, 10, 2),
    );
    expect(OurlyRelationship.startDay({'createdAt': Timestamp.now()}), isNull);
    expect(OurlyRelationship.startDay(null), isNull);
  });
}
