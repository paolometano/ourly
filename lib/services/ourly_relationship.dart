import 'package:cloud_firestore/cloud_firestore.dart';

/// UTC date values represent calendar days in the Philippines, without DST or
/// the phone's timezone changing the anniversary or day count.
class OurlyRelationship {
  static DateTime manilaDay(DateTime instant) {
    final local = instant.toUtc().add(const Duration(hours: 8));
    return DateTime.utc(local.year, local.month, local.day);
  }

  static DateTime? startDay(Map<String, dynamic>? data) {
    final value = data?['relationshipStartDate'];
    // An account's creation time is not a relationship anniversary.
    return value is Timestamp ? manilaDay(value.toDate()) : null;
  }

  static Timestamp timestampForDay(DateTime day) => Timestamp.fromDate(
    DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).subtract(const Duration(hours: 8)),
  );

  static int daysTogether(DateTime start, {DateTime? now}) {
    final days = manilaDay(now ?? DateTime.now())
        .difference(DateTime.utc(start.year, start.month, start.day))
        .inDays;
    return days < 0 ? 0 : days;
  }
}
