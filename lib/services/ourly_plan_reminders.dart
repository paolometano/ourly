/// A chosen time is interpreted in the device's local zone, then Firestore
/// stores the resulting instant. Date-only plans use 9 AM, as shown in the form.
DateTime? planReminderAt(DateTime date, String time, DateTime now) {
  var hour = 9, minute = 0;
  final match = RegExp(
    r'^(\d{1,2}):(\d{2})\s*([AP]M)?$',
    caseSensitive: false,
  ).firstMatch(time.trim());
  if (match != null) {
    final parsedHour = int.parse(match[1]!);
    final parsedMinute = int.parse(match[2]!);
    final period = match[3]?.toUpperCase();
    if (parsedMinute <= 59 &&
        (period == null
            ? parsedHour <= 23
            : parsedHour >= 1 && parsedHour <= 12)) {
      hour = period == null
          ? parsedHour
          : parsedHour % 12 + (period == 'PM' ? 12 : 0);
      minute = parsedMinute;
    }
  }
  final reminder = DateTime(
    date.year,
    date.month,
    date.day,
    hour,
    minute,
  ).subtract(const Duration(minutes: 15));
  return reminder.isAfter(now) ? reminder : null;
}
