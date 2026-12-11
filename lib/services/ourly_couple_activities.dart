import 'package:cloud_firestore/cloud_firestore.dart';

import 'ourly_relationship.dart';

const ourlyDailyQuestions = <String>[
  'What made you smile today?',
  'What is one small thing I do that makes you feel loved?',
  'Where should we go on our next spontaneous date?',
  'What memory of us always makes you laugh?',
  'What is something new you would love to learn together?',
  'What song feels like our relationship right now?',
  'What is one dream you hope we make real together?',
  'When did you feel closest to me this week?',
  'What meal should we cook together soon?',
  'What quality in me are you grateful for today?',
  'If we could wake up anywhere tomorrow, where would it be?',
  'What tradition would you like us to create?',
  'What is your favorite ordinary moment with me?',
  'How can I support you better this week?',
  'What adventure belongs on our bucket list?',
  'What do you hope we remember about this season of our lives?',
  'What is one thing you are proud of us for?',
  'Which of our photos tells the best story?',
  'What would our perfect slow Sunday look like?',
  'What are you most excited to experience together next?',
  'What is a silly challenge we should try as a couple?',
  'What place from your childhood would you like to show me?',
  'What has love taught you lately?',
  'What compliment from me has stayed with you?',
  'What can we celebrate, even if it feels small?',
  'Which future milestone do you picture most clearly?',
  'What helps you feel heard during a difficult conversation?',
  'What is one kindness we can do for each other tomorrow?',
  'What fictional couple would be fun to double-date with?',
  'What do you love about the life we are building?',
  'What is one question you have always wanted to ask me?',
];

class OurlyDailyQuestion {
  static DateTime manilaDay(DateTime instant) =>
      OurlyRelationship.manilaDay(instant);

  static String dayKey(DateTime instant) {
    final day = manilaDay(instant);
    return '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  }

  static int indexFor(String coupleId, DateTime instant) {
    var hash = 0x811c9dc5;
    for (final unit in '$coupleId:${dayKey(instant)}'.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    return hash % ourlyDailyQuestions.length;
  }

  static String questionFor(String coupleId, DateTime instant) =>
      ourlyDailyQuestions[indexFor(coupleId, instant)];

  static int questionIdFromData(
    Map<String, dynamic> data, {
    required String dayKey,
  }) {
    final storedDayKey = data['dayKey'];
    if (storedDayKey != null &&
        (storedDayKey is! String || storedDayKey != dayKey)) {
      throw StateError(
        'The saved shared question has an invalid date. Your answers and history are safe; retry or contact support.',
      );
    }

    final storedId = data['questionId'];
    if (storedId == null) {
      for (final field in ['question', 'questionText']) {
        final legacyText = data[field];
        if (legacyText is String && legacyText.trim().isNotEmpty) {
          final legacyId = ourlyDailyQuestions.indexOf(legacyText.trim());
          if (legacyId < 0) {
            throw StateError(
              'The saved shared question is not recognized. Your answers and history are safe; retry or contact support.',
            );
          }
          return legacyId;
        }
      }
      throw StateError(
        'The saved shared question is incomplete. Your answers and history are safe; retry or contact support.',
      );
    }

    final id = storedId is int ? storedId : int.tryParse('$storedId');
    if (id == null || id < 0 || id >= ourlyDailyQuestions.length) {
      throw StateError(
        'The saved shared question is invalid. Your answers and history are safe; retry or contact support.',
      );
    }
    return id;
  }

  static String? historyTextFromData(Map<String, dynamic> data) {
    final storedId = data['questionId'];
    final id = storedId is int ? storedId : int.tryParse('$storedId');
    if (id != null && id >= 0 && id < ourlyDailyQuestions.length) {
      return ourlyDailyQuestions[id];
    }
    for (final field in ['question', 'questionText']) {
      final text = data[field];
      if (text is String && ourlyDailyQuestions.contains(text.trim())) {
        return text.trim();
      }
    }
    return null;
  }
}

enum OurlySpecialDateType { birthday, custom }

enum OurlyBucketCategory { travel, food, dates, adventures, other }

class OurlyCalendar {
  static int daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  static DateTime occurrence({
    required DateTime source,
    required DateTime now,
    required bool yearly,
  }) {
    final today = OurlyRelationship.manilaDay(now);
    if (!yearly) return DateTime.utc(source.year, source.month, source.day);
    DateTime inYear(int year) => DateTime.utc(
      year,
      source.month,
      source.day.clamp(1, daysInMonth(year, source.month)),
    );
    final current = inYear(today.year);
    return current.isBefore(today) ? inYear(today.year + 1) : current;
  }

  static DateTime nextMonthsary(DateTime anniversary, DateTime now) {
    final today = OurlyRelationship.manilaDay(now);
    for (var offset = 0; offset <= 12; offset++) {
      final rawMonth = today.month + offset;
      final year = today.year + (rawMonth - 1) ~/ 12;
      final month = (rawMonth - 1) % 12 + 1;
      final day = anniversary.day.clamp(1, daysInMonth(year, month));
      final candidate = DateTime.utc(year, month, day);
      if (!candidate.isBefore(today)) return candidate;
    }
    throw StateError('Unable to calculate the next monthsary.');
  }

  static Duration until(DateTime date, {DateTime? now}) {
    final targetDay = OurlyRelationship.manilaDay(date);
    final today = OurlyRelationship.manilaDay(now ?? DateTime.now());
    final difference = targetDay.difference(today);
    return difference.isNegative ? Duration.zero : difference;
  }
}

class OurlyCoupleActivitiesRepository {
  OurlyCoupleActivitiesRepository({
    required this.coupleId,
    required this.uid,
    FirebaseFirestore? firestore,
  }) : _db = firestore ?? FirebaseFirestore.instance;

  final String coupleId;
  final String uid;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get couple =>
      _db.collection('couples').doc(coupleId);
  CollectionReference<Map<String, dynamic>> collection(String name) =>
      couple.collection(name);

  DocumentReference<Map<String, dynamic>> questionDay(String dayKey) =>
      collection('dailyQuestions').doc(dayKey);
  DocumentReference<Map<String, dynamic>> answer(
    String dayKey,
    String answerUid,
  ) => questionDay(dayKey).collection('answers').doc(answerUid);

  Future<int> ensureDailyQuestion({DateTime? now}) async {
    final instant = now ?? DateTime.now();
    final key = OurlyDailyQuestion.dayKey(instant);
    final fallback = OurlyDailyQuestion.indexFor(coupleId, instant);
    final day = questionDay(key);
    var questionId = fallback;
    await _db.runTransaction((tx) async {
      final current = await tx.get(day);
      questionId = _ensureQuestionDocument(tx, current, key, fallback);
    });
    return questionId;
  }

  Future<void> submitDailyAnswer(String text, {DateTime? now}) async {
    final value = text.trim();
    if (value.isEmpty || value.length > 1000) {
      throw const FormatException('Answers must be 1–1000 characters.');
    }
    final instant = now ?? DateTime.now();
    final key = OurlyDailyQuestion.dayKey(instant);
    final questionId = OurlyDailyQuestion.indexFor(coupleId, instant);
    final day = questionDay(key);
    final mine = answer(key, uid);
    await _db.runTransaction((tx) async {
      final existing = await tx.get(mine);
      if (existing.exists) throw StateError('You already answered today.');
      final currentDay = await tx.get(day);
      _ensureQuestionDocument(tx, currentDay, key, questionId);
      tx.set(mine, {
        'uid': uid,
        'text': value,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  int _ensureQuestionDocument(
    Transaction tx,
    DocumentSnapshot<Map<String, dynamic>> current,
    String key,
    int fallback,
  ) {
    if (!current.exists) {
      tx.set(questionDay(key), {
        'dayKey': key,
        'questionId': fallback,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return fallback;
    }

    final data = current.data() ?? const <String, dynamic>{};
    final questionId = OurlyDailyQuestion.questionIdFromData(
      data,
      dayKey: key,
    );
    return questionId;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> questionHistory() =>
      collection('dailyQuestions')
          .orderBy('dayKey', descending: true)
          .limit(30)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> specialDates() =>
      collection('specialDates').orderBy('date').snapshots();

  Future<String> saveSpecialDate({
    String? id,
    required String title,
    required OurlySpecialDateType type,
    required DateTime date,
    required bool yearly,
    required bool reminderEnabled,
  }) async {
    final value = title.trim();
    if (value.isEmpty || value.length > 100)
      throw const FormatException('Title is required.');
    final ref = id == null
        ? collection('specialDates').doc()
        : collection('specialDates').doc(id);
    final old = id == null ? null : (await ref.get()).data();
    await ref.set({
      'title': value,
      'type': type.name,
      'date': OurlyRelationship.timestampForDay(date),
      'yearly': yearly,
      'reminderEnabled': reminderEnabled,
      'createdBy': old?['createdBy'] ?? uid,
      'createdAt': old?['createdAt'] ?? FieldValue.serverTimestamp(),
      'updatedBy': uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> bucketItems() =>
      collection('bucketItems')
          .orderBy('createdAt', descending: true)
          .snapshots();

  Future<void> saveBucketItem({
    String? id,
    required String title,
    required String description,
    required OurlyBucketCategory category,
    DateTime? targetDate,
    String? photoUrl,
    String? photoPublicId,
  }) async {
    final value = title.trim();
    if (value.isEmpty ||
        value.length > 120 ||
        description.trim().length > 1000) {
      throw const FormatException(
        'Use a title up to 120 and description up to 1000 characters.',
      );
    }
    final ref = id == null
        ? collection('bucketItems').doc()
        : collection('bucketItems').doc(id);
    final old = id == null ? null : (await ref.get()).data();
    await ref.set({
      'title': value,
      'description': description.trim(),
      'category': category.name,
      'targetDate': targetDate == null
          ? null
          : OurlyRelationship.timestampForDay(targetDate),
      'photoUrl': photoUrl ?? old?['photoUrl'] ?? '',
      if (photoPublicId != null || old?['photoPublicId'] != null)
        'photoPublicId': photoPublicId ?? old?['photoPublicId'],
      'completed': old?['completed'] ?? false,
      'completedBy': old?['completedBy'],
      'completedAt': old?['completedAt'],
      'createdBy': old?['createdBy'] ?? uid,
      'createdAt': old?['createdAt'] ?? FieldValue.serverTimestamp(),
      'updatedBy': uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> setBucketCompleted(String id, bool completed) =>
      collection('bucketItems')
          .doc(id)
          .update(bucketCompletionUpdate(uid, completed));

  static Map<String, Object?> bucketCompletionUpdate(
    String uid,
    bool completed,
  ) => {
    'completed': completed,
    'completedBy': completed ? uid : null,
    'completedAt': completed ? FieldValue.serverTimestamp() : null,
    'updatedBy': uid,
    'updatedAt': FieldValue.serverTimestamp(),
  };

  static List<T> chronological<T>(
    Iterable<T> values,
    DateTime Function(T) dateOf,
  ) => values.toList()..sort((a, b) => dateOf(a).compareTo(dateOf(b)));

  Stream<QuerySnapshot<Map<String, dynamic>>> milestones() =>
      collection('milestones').orderBy('date').snapshots();

  Future<String> saveMilestone({
    String? id,
    required String title,
    required String description,
    required String type,
    required DateTime date,
    String memoryId = '',
  }) async {
    final value = title.trim();
    if (value.isEmpty ||
        value.length > 120 ||
        description.trim().length > 1000) {
      throw const FormatException(
        'Use a title up to 120 and description up to 1000 characters.',
      );
    }
    final ref = id == null
        ? collection('milestones').doc()
        : collection('milestones').doc(id);
    final old = id == null ? null : (await ref.get()).data();
    await ref.set({
      'title': value,
      'description': description.trim(),
      'type': type,
      'date': OurlyRelationship.timestampForDay(date),
      'memoryId': memoryId,
      'createdBy': old?['createdBy'] ?? uid,
      'createdAt': old?['createdAt'] ?? FieldValue.serverTimestamp(),
      'updatedBy': uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  Future<void> delete(String collectionName, String id) =>
      collection(collectionName).doc(id).delete();
}
