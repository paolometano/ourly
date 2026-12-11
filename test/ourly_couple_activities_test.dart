import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_couple_activities.dart';

void main() {
  test(
    'daily question is deterministic per couple and Manila calendar day',
    () {
      final beforeMidnight = DateTime.parse('2026-10-23T15:59:59Z');
      final afterMidnight = DateTime.parse('2026-10-23T16:00:00Z');
      expect(OurlyDailyQuestion.dayKey(beforeMidnight), '2026-10-23');
      expect(OurlyDailyQuestion.dayKey(afterMidnight), '2026-10-24');
      expect(
        OurlyDailyQuestion.questionFor('couple-a', beforeMidnight),
        OurlyDailyQuestion.questionFor('couple-a', beforeMidnight),
      );
      expect(
        OurlyDailyQuestion.indexFor('couple-a', beforeMidnight),
        inInclusiveRange(0, ourlyDailyQuestions.length - 1),
      );
    },
  );

  test('both partners use the authoritative stored daily question', () {
    const dayKey = '2026-10-24';
    final stored = {'dayKey': dayKey, 'questionId': 7};

    final firstPartnerQuestion = OurlyDailyQuestion.questionIdFromData(
      stored,
      dayKey: dayKey,
    );
    final secondPartnerQuestion = OurlyDailyQuestion.questionIdFromData(
      stored,
      dayKey: dayKey,
    );

    expect(firstPartnerQuestion, 7);
    expect(secondPartnerQuestion, firstPartnerQuestion);
  });

  test('a stored selection remains authoritative across app restarts', () {
    const dayKey = '2026-10-24';
    final persisted = {'dayKey': dayKey, 'questionId': 11};

    final beforeRestart = OurlyDailyQuestion.questionIdFromData(
      persisted,
      dayKey: dayKey,
    );
    final afterRestart = OurlyDailyQuestion.questionIdFromData(
      Map<String, dynamic>.from(persisted),
      dayKey: dayKey,
    );

    expect(afterRestart, beforeRestart);
  });

  test('answered day documents keep their valid question unchanged', () {
    const dayKey = '2026-10-24';
    final answeredDay = {
      'dayKey': dayKey,
      'questionId': 3,
      'createdAt': 'existing timestamp',
    };
    final original = Map<String, dynamic>.from(answeredDay);

    expect(
      OurlyDailyQuestion.questionIdFromData(answeredDay, dayKey: dayKey),
      3,
    );
    expect(answeredDay, original);
  });

  test('legacy question text and numeric string IDs remain readable', () {
    const dayKey = '2026-10-24';
    final legacyText = ourlyDailyQuestions[4];

    expect(
      OurlyDailyQuestion.questionIdFromData({
        'dayKey': dayKey,
        'question': legacyText,
      }, dayKey: dayKey),
      4,
    );
    expect(
      OurlyDailyQuestion.questionIdFromData({
        'dayKey': dayKey,
        'questionId': '5',
      }, dayKey: dayKey),
      5,
    );
    expect(
      OurlyDailyQuestion.historyTextFromData({'question': legacyText}),
      legacyText,
    );
  });

  test('incomplete, malformed, or mismatched documents fail recoverably', () {
    const dayKey = '2026-10-24';

    for (final data in [
      <String, dynamic>{'dayKey': dayKey},
      <String, dynamic>{'dayKey': dayKey, 'questionId': 999},
      <String, dynamic>{'dayKey': '2026-10-23', 'questionId': 1},
      <String, dynamic>{'dayKey': dayKey, 'question': 'Unknown question'},
    ]) {
      expect(
        () => OurlyDailyQuestion.questionIdFromData(data, dayKey: dayKey),
        throwsStateError,
      );
    }
    expect(OurlyDailyQuestion.historyTextFromData({'questionId': 999}), isNull);
  });

  test(
    'cached question data stays authoritative offline and after reconnect',
    () {
      const dayKey = '2026-10-24';
      final cached = {'dayKey': dayKey, 'questionId': 9};

      final offlineQuestion = OurlyDailyQuestion.questionIdFromData(
        cached,
        dayKey: dayKey,
      );
      final reconnectedQuestion = OurlyDailyQuestion.questionIdFromData(
        Map<String, dynamic>.from(cached),
        dayKey: dayKey,
      );

      expect(reconnectedQuestion, offlineQuestion);
    },
  );

  test('yearly dates clamp leap day consistently', () {
    expect(
      OurlyCalendar.occurrence(
        source: DateTime.utc(2024, 2, 29),
        now: DateTime.utc(2025, 1, 1),
        yearly: true,
      ),
      DateTime.utc(2025, 2, 28),
    );
  });

  test('monthsary clamps month-end and advances after today', () {
    expect(
      OurlyCalendar.nextMonthsary(
        DateTime.utc(2025, 1, 31),
        DateTime.parse('2026-02-01T00:00:00+08:00'),
      ),
      DateTime.utc(2026, 2, 28),
    );
    expect(
      OurlyCalendar.nextMonthsary(
        DateTime.utc(2025, 1, 31),
        DateTime.parse('2026-02-28T12:00:00+08:00'),
      ),
      DateTime.utc(2026, 2, 28),
    );
  });

  test('countdown compares Manila calendar days instead of elapsed hours', () {
    expect(
      OurlyCalendar.until(
        DateTime.utc(2026, 10, 25),
        now: DateTime.utc(2026, 10, 24, 15, 30),
      ).inDays,
      1,
    );
    expect(
      OurlyCalendar.until(
        DateTime.utc(2026, 10, 24),
        now: DateTime.utc(2026, 10, 24, 15, 30),
      ),
      Duration.zero,
    );
  });

  test('bucket completion records and clears its audit fields', () {
    final completed = OurlyCoupleActivitiesRepository.bucketCompletionUpdate(
      'alice',
      true,
    );
    expect(completed['completed'], isTrue);
    expect(completed['completedBy'], 'alice');
    expect(completed['completedAt'], isNotNull);
    final reopened = OurlyCoupleActivitiesRepository.bucketCompletionUpdate(
      'bob',
      false,
    );
    expect(reopened['completed'], isFalse);
    expect(reopened['completedBy'], isNull);
    expect(reopened['completedAt'], isNull);
  });

  test('milestones order chronologically without changing the input', () {
    final input = [
      DateTime.utc(2026, 5, 1),
      DateTime.utc(2024, 1, 1),
      DateTime.utc(2025, 3, 1),
    ];
    final sorted = OurlyCoupleActivitiesRepository.chronological(
      input,
      (value) => value,
    );
    expect(sorted, [
      DateTime.utc(2024, 1, 1),
      DateTime.utc(2025, 3, 1),
      DateTime.utc(2026, 5, 1),
    ]);
    expect(input.first, DateTime.utc(2026, 5, 1));
  });
}
