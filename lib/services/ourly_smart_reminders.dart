import 'ourly_couple_activities.dart';

const ourlyReminderLeadLabels = <int, String>{
  0: 'At event time',
  60: '1 hour before',
  1440: '1 day before',
  10080: '1 week before',
};

class OurlySmartReminders {
  static DateTime eventTime(DateTime date, String time) {
    var hour = 9;
    var minute = 0;
    final match = RegExp(
      r'^(\d{1,2}):(\d{2})\s*([AP]M)?$',
      caseSensitive: false,
    ).firstMatch(time.trim());
    if (match != null) {
      final rawHour = int.parse(match[1]!);
      final rawMinute = int.parse(match[2]!);
      final period = match[3]?.toUpperCase();
      if (rawMinute < 60 &&
          (period == null ? rawHour < 24 : rawHour >= 1 && rawHour <= 12)) {
        hour = period == null
            ? rawHour
            : rawHour % 12 + (period == 'PM' ? 12 : 0);
        minute = rawMinute;
      }
    }
    return DateTime(date.year, date.month, date.day, hour, minute);
  }

  static List<DateTime> scheduleTimes({
    required DateTime event,
    required Iterable<int> leadMinutes,
    required DateTime now,
  }) =>
      leadMinutes
          .where(ourlyReminderLeadLabels.containsKey)
          .map((minutes) => event.subtract(Duration(minutes: minutes)))
          .where((instant) => instant.isAfter(now))
          .toSet()
          .toList()
        ..sort();

  static DateTime annualEvent(DateTime source, DateTime now) {
    final day = OurlyCalendar.occurrence(
      source: source,
      now: now,
      yearly: true,
    );
    return DateTime(day.year, day.month, day.day, 9);
  }

  static String eventKey(String kind, String documentId, int leadMinutes) =>
      'smart:$kind:$documentId:$leadMinutes';
}
