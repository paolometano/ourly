import 'package:cloud_firestore/cloud_firestore.dart';

/// UTC date values represent calendar days in the Philippines, without DST or
/// the phone's timezone changing the anniversary or day count.
class OurlyRelationship {
  static DateTime manilaDay(DateTime instant) {
    final local = instant.toUtc().add(const Duration(hours: 8));
    return DateTime.utc(local.year, local.month, local.day);
  }

  static DateTime? startDay(Map<String, dynamic>? data) {
    if (data?['anniversaryConfirmed'] != true) return null;
    final value = data?['relationshipStartDate'];
    // An account's creation time is not a relationship anniversary.
    return value is Timestamp ? manilaDay(value.toDate()) : null;
  }

  /// Compare the originally displayed revision inside a transaction. A retry
  /// must never silently overwrite the other partner's intervening edit.
  static Future<void> save({
    required String coupleId,
    required String uid,
    required DateTime day,
    required Map<String, dynamic> original,
  }) async {
    if (DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).isAfter(manilaDay(DateTime.now()))) {
      throw Exception('Choose today or a past date.');
    }
    final ref = FirebaseFirestore.instance.collection('couples').doc(coupleId);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final current = (await tx.get(ref)).data();
      final members = current?['memberIds'];
      if (current == null ||
          members is! List ||
          members.length != 2 ||
          !members.contains(uid)) {
        throw Exception(
          'Only members of a paired shared space can set its anniversary.',
        );
      }
      for (final field in [
        'relationshipStartDate',
        'anniversaryConfirmed',
        'anniversaryUpdatedAt',
      ]) {
        if (current[field] != original[field]) {
          throw Exception(
            'Your partner updated this date. Reopen this screen to review it.',
          );
        }
      }
      tx.update(ref, {
        'relationshipStartDate': timestampForDay(day),
        'anniversaryConfirmed': true,
        'anniversaryUpdatedAt': FieldValue.serverTimestamp(),
        'anniversaryUpdatedBy': uid,
      });
    });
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

  static OurlyRelationshipDuration duration(DateTime start, {DateTime? now}) {
    final first = DateTime.utc(start.year, start.month, start.day);
    final today = manilaDay(now ?? DateTime.now());
    if (first.isAfter(today)) return const OurlyRelationshipDuration(0, 0, 0);
    var years = today.year - first.year;
    var anchor = _clampedDate(first.year + years, first.month, first.day);
    if (anchor.isAfter(today)) {
      years--;
      anchor = _clampedDate(first.year + years, first.month, first.day);
    }
    var months = (today.year - anchor.year) * 12 + today.month - anchor.month;
    var monthAnchor = _addMonths(anchor, months);
    if (monthAnchor.isAfter(today)) {
      months--;
      monthAnchor = _addMonths(anchor, months);
    }
    return OurlyRelationshipDuration(
      years,
      months,
      today.difference(monthAnchor).inDays,
    );
  }

  static DateTime _clampedDate(int year, int month, int day) => DateTime.utc(
    year,
    month,
    day.clamp(1, DateTime.utc(year, month + 1, 0).day),
  );

  static DateTime _addMonths(DateTime source, int count) {
    final raw = source.month - 1 + count;
    final year = source.year + raw ~/ 12;
    final month = raw % 12 + 1;
    return _clampedDate(year, month, source.day);
  }
}

class OurlyRelationshipDuration {
  const OurlyRelationshipDuration(this.years, this.months, this.days);
  final int years, months, days;

  String get label {
    final parts = <String>[];
    if (years > 0) parts.add('$years ${years == 1 ? 'year' : 'years'}');
    if (months > 0) parts.add('$months ${months == 1 ? 'month' : 'months'}');
    if (days > 0 || parts.isEmpty)
      parts.add('$days ${days == 1 ? 'day' : 'days'}');
    return parts.join(', ');
  }
}
