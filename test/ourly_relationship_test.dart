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

  test('leap years and year boundaries use whole calendar days', () {
    expect(
      OurlyRelationship.daysTogether(
        DateTime(2024, 2, 28),
        now: DateTime.parse('2024-03-01T00:00:00+08:00'),
      ),
      2,
    );
    expect(
      OurlyRelationship.daysTogether(
        DateTime(2025, 12, 31),
        now: DateTime.parse('2026-01-01T00:00:00+08:00'),
      ),
      1,
    );
  });

  test('stored anniversary round trips without using account creation', () {
    final day = DateTime(2025, 10, 2);
    final timestamp = OurlyRelationship.timestampForDay(day);
    expect(timestamp.toDate().toUtc(), DateTime.utc(2025, 10, 1, 16));
    expect(
      OurlyRelationship.startDay({
        'relationshipStartDate': timestamp,
        'anniversaryConfirmed': true,
      }),
      DateTime.utc(2025, 10, 2),
    );
    expect(OurlyRelationship.startDay({'createdAt': Timestamp.now()}), isNull);
    expect(
      OurlyRelationship.startDay({'relationshipStartDate': timestamp}),
      isNull,
    );
    expect(OurlyRelationship.startDay(null), isNull);
  });

  test('calendar duration handles month ends and leap anniversaries', () {
    expect(
      OurlyRelationship.duration(
        DateTime.utc(2024, 1, 31),
        now: DateTime.parse('2025-03-01T00:00:00+08:00'),
      ).label,
      '1 year, 1 month, 1 day',
    );
    final leap = OurlyRelationship.duration(
      DateTime.utc(2024, 2, 29),
      now: DateTime.parse('2025-02-28T12:00:00+08:00'),
    );
    expect((leap.years, leap.months, leap.days), (1, 0, 0));
  });
}
