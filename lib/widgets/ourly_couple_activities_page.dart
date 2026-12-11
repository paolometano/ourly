import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/ourly_couple_activities.dart';
import '../services/ourly_media.dart';
import '../services/ourly_notifications.dart';
import '../services/ourly_preferences.dart';
import '../services/ourly_relationship.dart';
import '../services/ourly_smart_reminders.dart';

class OurlyCoupleActivitiesPage extends StatelessWidget {
  const OurlyCoupleActivitiesPage({
    super.key,
    required this.uid,
    required this.coupleId,
  });
  final String uid;
  final String coupleId;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Couple Activities'),
        bottom: const TabBar(
          isScrollable: true,
          tabs: [
            Tab(icon: Icon(Icons.question_answer_rounded), text: 'Daily'),
            Tab(icon: Icon(Icons.event_rounded), text: 'Dates'),
            Tab(icon: Icon(Icons.checklist_rounded), text: 'Bucket List'),
            Tab(icon: Icon(Icons.auto_awesome_rounded), text: 'Milestones'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _DailyQuestions(uid: uid, coupleId: coupleId),
          _SpecialDates(uid: uid, coupleId: coupleId),
          _BucketList(uid: uid, coupleId: coupleId),
          _Milestones(uid: uid, coupleId: coupleId),
        ],
      ),
    ),
  );
}

class OurlyNextCelebrationCard extends StatelessWidget {
  const OurlyNextCelebrationCard({
    super.key,
    required this.uid,
    required this.coupleId,
    required this.onTap,
  });
  final String uid, coupleId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final room = _repo(uid, coupleId);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: room.couple.snapshots(),
      builder: (context, couple) =>
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: room.specialDates(),
            builder: (context, dates) {
              final upcoming = <({String title, DateTime date})>[];
              final start = OurlyRelationship.startDay(couple.data?.data());
              if (start != null) {
                upcoming.add((
                  title: 'Anniversary',
                  date: OurlyCalendar.occurrence(
                    source: start,
                    now: DateTime.now(),
                    yearly: true,
                  ),
                ));
                upcoming.add((
                  title: 'Monthsary',
                  date: OurlyCalendar.nextMonthsary(start, DateTime.now()),
                ));
              }
              for (final doc in dates.data?.docs ?? const []) {
                final data = doc.data();
                final source = data['date'] as Timestamp?;
                if (source != null)
                  upcoming.add((
                    title: data['title'] as String? ?? 'Special date',
                    date: OurlyCalendar.occurrence(
                      source: source.toDate(),
                      now: DateTime.now(),
                      yearly: data['yearly'] == true,
                    ),
                  ));
              }
              upcoming.sort((a, b) => a.date.compareTo(b.date));
              final next = upcoming.firstOrNull;
              return Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 146),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    onTap: onTap,
                    leading: const Icon(Icons.celebration_rounded),
                    title: Text(
                      next == null
                          ? 'Couple Activities'
                          : 'Next: ${next.title}',
                    ),
                    subtitle: Text(
                      next == null
                          ? 'Questions, dates, goals, and milestones'
                          : '${_date(next.date)} · ${OurlyCalendar.until(next.date).inDays} days',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                  ),
                ),
              );
            },
          ),
    );
  }
}

OurlyCoupleActivitiesRepository _repo(String uid, String coupleId) =>
    OurlyCoupleActivitiesRepository(uid: uid, coupleId: coupleId);

void _error(BuildContext context, Object error) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text('$error')));

Future<void> _run(BuildContext context, Future<void> operation) async {
  try {
    await operation;
  } catch (error) {
    if (context.mounted) _error(context, error);
  }
}

Future<void> _cancelActivityReminders(String kind, String id) async {
  for (final lead in ourlyReminderLeadLabels.keys) {
    await OurlyNotifications.instance.cancelSmartReminder(
      OurlySmartReminders.eventKey(kind, id, lead),
    );
  }
}

Future<void> _scheduleActivityReminder({
  required String kind,
  required String id,
  required String coupleId,
  required DateTime event,
  required String title,
  required String preference,
}) async {
  await _cancelActivityReminders(kind, id);
  if (!OurlyPreferences.instance.enabled(preference)) return;
  for (final lead in OurlyPreferences.instance.reminderLeadMinutes) {
    final scheduled = event.subtract(Duration(minutes: lead));
    if (!scheduled.isAfter(DateTime.now())) continue;
    await OurlyNotifications.instance.scheduleSmartReminder(
      eventKey: OurlySmartReminders.eventKey(kind, id, lead),
      scheduledAt: scheduled,
      title: title,
      body: 'Open Ourly to view the details.',
      type: kind,
      coupleId: coupleId,
    );
  }
}

Future<void> _deleteActivity(
  OurlyCoupleActivitiesRepository room,
  String collection,
  String id,
) async {
  await room.delete(collection, id);
  await _cancelActivityReminders(collection, id);
}

class _DialogControllers extends StatefulWidget {
  const _DialogControllers({required this.values, required this.builder});

  final List<String> values;
  final Widget Function(
    BuildContext context,
    StateSetter setState,
    List<TextEditingController> controllers,
  )
  builder;

  @override
  State<_DialogControllers> createState() => _DialogControllersState();
}

class _DialogControllersState extends State<_DialogControllers> {
  late final List<TextEditingController> controllers = widget.values
      .map((value) => TextEditingController(text: value))
      .toList(growable: false);

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StatefulBuilder(
    builder: (context, setState) =>
        widget.builder(context, setState, controllers),
  );
}

String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

Future<DateTime?> _pickDate(BuildContext context, DateTime initial) =>
    showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );

class _DailyQuestions extends StatefulWidget {
  const _DailyQuestions({required this.uid, required this.coupleId});
  final String uid, coupleId;
  @override
  State<_DailyQuestions> createState() => _DailyQuestionsState();
}

class _DailyQuestionsState extends State<_DailyQuestions> {
  final answer = TextEditingController();
  bool sending = false;
  bool _questionInitializing = true;
  bool _connectionWasUnavailable = false;
  Object? _questionInitializationError;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  late final OurlyCoupleActivitiesRepository room = _repo(
    widget.uid,
    widget.coupleId,
  );

  @override
  void initState() {
    super.initState();
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      (results) {
        final connected = results.any(
          (result) => result != ConnectivityResult.none,
        );
        if (!connected) {
          _connectionWasUnavailable = true;
        } else if (_connectionWasUnavailable) {
          _connectionWasUnavailable = false;
          if (!_questionInitializing && _questionInitializationError != null) {
            _retryQuestion();
          }
        }
      },
      onError: (Object error) {
        debugPrint('Daily question connectivity updates failed: $error');
      },
    );
    unawaited(_initializeQuestion());
  }

  @override
  void dispose() {
    unawaited(_connectivitySubscription?.cancel());
    answer.dispose();
    super.dispose();
  }

  Future<void> _initializeQuestion() async {
    try {
      await room.ensureDailyQuestion();
      if (mounted) setState(() => _questionInitializationError = null);
    } catch (error) {
      if (mounted) setState(() => _questionInitializationError = error);
    } finally {
      if (mounted) setState(() => _questionInitializing = false);
    }
  }

  void _retryQuestion() {
    setState(() {
      _questionInitializing = true;
      _questionInitializationError = null;
    });
    unawaited(_initializeQuestion());
  }

  Widget _questionUnavailable(Object? error) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, size: 36),
          const SizedBox(height: 12),
          const Text(
            'Unable to load today’s shared question. Your answers and history are safe.',
            textAlign: TextAlign.center,
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text('$error', textAlign: TextAlign.center),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _retryQuestion,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    ),
  );

  Future<void> _submit() async {
    setState(() => sending = true);
    try {
      await room.submitDailyAnswer(answer.text);
      answer.clear();
    } catch (error) {
      if (mounted) _error(context, error);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = OurlyDailyQuestion.dayKey(DateTime.now());
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: room.couple.snapshots(),
      builder: (context, couple) {
        if (couple.hasError)
          return const Center(
            child: Text('Unable to load the daily question.'),
          );
        if (!couple.hasData)
          return const Center(child: CircularProgressIndicator());
        final members = List<String>.from(
          couple.data!.data()?['memberIds'] ?? const [],
        );
        final partner = members.where((id) => id != widget.uid).firstOrNull;
        if (partner == null)
          return const _Empty(
            icon: Icons.people_outline,
            text: 'Connect with your partner to answer together.',
          );
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: room.questionDay(key).snapshots(),
          builder: (context, questionDay) {
            if (questionDay.hasError) {
              return _questionUnavailable(questionDay.error);
            }
            if (!questionDay.hasData || !questionDay.data!.exists) {
              if (_questionInitializing) {
                return const Center(child: CircularProgressIndicator());
              }
              return _questionUnavailable(
                _questionInitializationError ??
                    'No shared question document is available.',
              );
            }

            late final int questionId;
            try {
              questionId = OurlyDailyQuestion.questionIdFromData(
                questionDay.data!.data() ?? const <String, dynamic>{},
                dayKey: key,
              );
            } on StateError catch (error) {
              return _questionUnavailable(error);
            }

            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: room.answer(key, widget.uid).snapshots(),
              builder: (context, mine) {
                if (mine.hasError)
                  return const Center(
                    child: Text('Unable to load your answer.'),
                  );
                final myData = mine.data?.data();
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: myData == null
                      ? null
                      : room.answer(key, partner).snapshots(),
                  builder: (context, theirs) {
                    final partnerData = theirs.data?.data();
                    return ListView(
                      padding: const EdgeInsets.all(18),
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                Text(
                                  'Question for $key',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  ourlyDailyQuestions[questionId],
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 18),
                                if (myData == null) ...[
                                  TextField(
                                    controller: answer,
                                    maxLength: 1000,
                                    minLines: 3,
                                    maxLines: 6,
                                    decoration: const InputDecoration(
                                      labelText: 'Your answer',
                                      alignLabelWithHint: true,
                                    ),
                                  ),
                                  FilledButton.icon(
                                    onPressed: sending ? null : _submit,
                                    icon: const Icon(Icons.lock_rounded),
                                    label: Text(
                                      sending ? 'Saving…' : 'Submit privately',
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Your partner cannot read this until they also submit. Daily answers are shared couple data, not end-to-end encrypted.',
                                    textAlign: TextAlign.center,
                                  ),
                                ] else ...[
                                  _Answer(
                                    label: 'You',
                                    text: myData['text'] as String? ?? '',
                                  ),
                                  const SizedBox(height: 10),
                                  partnerData == null
                                      ? const ListTile(
                                          leading: Icon(
                                            Icons.hourglass_top_rounded,
                                          ),
                                          title: Text(
                                            'Waiting for your partner',
                                          ),
                                          subtitle: Text(
                                            'Both responses reveal together.',
                                          ),
                                        )
                                      : _Answer(
                                          label: 'Partner',
                                          text:
                                              partnerData['text'] as String? ??
                                              '',
                                        ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Previous questions',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                          stream: room.questionHistory(),
                          builder: (context, history) {
                            if (history.hasError)
                              return const Text(
                                'Unable to load question history.',
                              );
                            final docs =
                                history.data?.docs
                                    .where((doc) => doc.id != key)
                                    .toList() ??
                                [];
                            if (docs.isEmpty)
                              return const Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'Your shared history will appear here.',
                                ),
                              );
                            return Column(
                              children: docs
                                  .map(
                                    (doc) => ListTile(
                                      leading: const Icon(
                                        Icons.favorite_outline_rounded,
                                      ),
                                      title: Text(
                                        OurlyDailyQuestion.historyTextFromData(
                                              doc.data(),
                                            ) ??
                                            'Question unavailable',
                                      ),
                                      subtitle: Text(doc.id),
                                      onTap: () => _showHistory(
                                        context,
                                        room,
                                        doc.id,
                                        partner,
                                      ),
                                    ),
                                  )
                                  .toList(),
                            );
                          },
                        ),
                      ],
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

Future<void> _showHistory(
  BuildContext context,
  OurlyCoupleActivitiesRepository room,
  String key,
  String partner,
) async {
  try {
    final mine = await room.answer(key, room.uid).get();
    if (!mine.exists)
      throw StateError(
        'You did not answer this question, so its responses remain private.',
      );
    final theirs = await room.answer(key, partner).get();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(key),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Answer(label: 'You', text: mine.data()?['text'] as String? ?? ''),
            const SizedBox(height: 8),
            theirs.exists
                ? _Answer(
                    label: 'Partner',
                    text: theirs.data()?['text'] as String? ?? '',
                  )
                : const Text('Your partner has not answered.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  } catch (error) {
    if (context.mounted) _error(context, error);
  }
}

class _Answer extends StatelessWidget {
  const _Answer({required this.label, required this.text});
  final String label, text;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 5),
        Text(text),
      ],
    ),
  );
}

class _SpecialDates extends StatelessWidget {
  const _SpecialDates({required this.uid, required this.coupleId});
  final String uid, coupleId;
  @override
  Widget build(BuildContext context) {
    final room = _repo(uid, coupleId);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: room.couple.snapshots(),
      builder: (context, couple) =>
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: room.specialDates(),
            builder: (context, dates) {
              if (couple.hasError || dates.hasError)
                return const Center(
                  child: Text('Unable to load special dates.'),
                );
              if (!couple.hasData || !dates.hasData)
                return const Center(child: CircularProgressIndicator());
              final start = OurlyRelationship.startDay(couple.data!.data());
              final docs = dates.data!.docs;
              return ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  if (start == null)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.favorite_outline),
                        title: const Text('Set your anniversary'),
                        subtitle: const Text(
                          'Required before monthsaries can be calculated.',
                        ),
                        trailing: const Icon(Icons.edit_calendar),
                        onTap: () => _setAnniversary(
                          context,
                          room,
                          couple.data!.data()!,
                        ),
                      ),
                    )
                  else ...[
                    _DateTile(
                      title: 'Anniversary',
                      date: OurlyCalendar.occurrence(
                        source: start,
                        now: DateTime.now(),
                        yearly: true,
                      ),
                      icon: Icons.favorite_rounded,
                    ),
                    _DateTile(
                      title: 'Next monthsary',
                      date: OurlyCalendar.nextMonthsary(start, DateTime.now()),
                      icon: Icons.calendar_month_rounded,
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _setAnniversary(context, room, couple.data!.data()!),
                      icon: const Icon(Icons.edit),
                      label: const Text('Change anniversary'),
                    ),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Birthdays & custom dates',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => _editSpecialDate(context, room),
                        icon: const Icon(Icons.add_circle),
                      ),
                    ],
                  ),
                  if (docs.isEmpty)
                    const _Empty(
                      icon: Icons.event_available_rounded,
                      text: 'Add a birthday or a date worth celebrating.',
                    ),
                  ...docs.map((doc) {
                    final data = doc.data();
                    final source = (data['date'] as Timestamp).toDate();
                    final next = OurlyCalendar.occurrence(
                      source: source,
                      now: DateTime.now(),
                      yearly: data['yearly'] == true,
                    );
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          data['type'] == 'birthday'
                              ? Icons.cake_rounded
                              : Icons.celebration_rounded,
                        ),
                        title: Text(data['title'] as String),
                        subtitle: Text(
                          '${_date(next)}${data['reminderEnabled'] == true ? ' · Reminder saved for Phase 3C' : ''}',
                        ),
                        onTap: () => _editSpecialDate(context, room, doc: doc),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => unawaited(
                            _run(
                              context,
                              _deleteActivity(room, 'specialDates', doc.id),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              );
            },
          ),
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({
    required this.title,
    required this.date,
    required this.icon,
  });
  final String title;
  final DateTime date;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final left = OurlyCalendar.until(date);
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(_date(date)),
        trailing: Text(
          '${left.inDays}d ${(left.inHours % 24)}h ${(left.inMinutes % 60)}m',
        ),
      ),
    );
  }
}

Future<void> _setAnniversary(
  BuildContext context,
  OurlyCoupleActivitiesRepository room,
  Map<String, dynamic> original,
) async {
  final current = OurlyRelationship.startDay(original) ?? DateTime.now();
  final selected = await _pickDate(context, current);
  if (selected == null) return;
  try {
    await OurlyRelationship.save(
      coupleId: room.coupleId,
      uid: room.uid,
      day: selected,
      original: original,
    );
  } catch (error) {
    if (context.mounted) _error(context, error);
  }
}

Future<void> _editSpecialDate(
  BuildContext context,
  OurlyCoupleActivitiesRepository room, {
  QueryDocumentSnapshot<Map<String, dynamic>>? doc,
}) async {
  final data = doc?.data();
  var date = (data?['date'] as Timestamp?)?.toDate() ?? DateTime.now();
  var type = OurlySpecialDateType.values.firstWhere(
    (v) => v.name == data?['type'],
    orElse: () => OurlySpecialDateType.custom,
  );
  var yearly = data?['yearly'] as bool? ?? true;
  var reminder = data?['reminderEnabled'] as bool? ?? false;
  var closing = false;
  final values = await showDialog<List<String>>(
    context: context,
    builder: (dialogContext) => _DialogControllers(
      values: [data?['title'] as String? ?? ''],
      builder: (context, setState, controllers) => AlertDialog(
        title: Text(doc == null ? 'Add special date' : 'Edit special date'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controllers[0],
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              DropdownButtonFormField(
                initialValue: type,
                items: OurlySpecialDateType.values
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(
                          v.name == 'birthday' ? 'Birthday' : 'Custom',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => type = v!),
              ),
              ListTile(
                title: const Text('Date'),
                subtitle: Text(_date(date)),
                onTap: () async {
                  final picked = await _pickDate(context, date);
                  if (picked != null) setState(() => date = picked);
                },
              ),
              SwitchListTile(
                value: yearly,
                onChanged: (v) => setState(() => yearly = v),
                title: const Text('Repeat yearly'),
              ),
              SwitchListTile(
                value: reminder,
                onChanged: (v) => setState(() => reminder = v),
                title: const Text('Reminder'),
                subtitle: const Text('Delivery arrives in Phase 3C'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext);
                  },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext, [controllers[0].text]);
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (values != null) {
    try {
      final id = await room.saveSpecialDate(
        id: doc?.id,
        title: values[0],
        type: type,
        date: date,
        yearly: yearly,
        reminderEnabled: reminder,
      );
      await _cancelActivityReminders('specialDates', id);
      if (reminder) {
        final event = yearly
            ? OurlySmartReminders.annualEvent(date, DateTime.now())
            : DateTime(date.year, date.month, date.day, 9);
        await _scheduleActivityReminder(
          kind: 'specialDates',
          id: id,
          coupleId: room.coupleId,
          event: event,
          title: 'Upcoming special date',
          preference: 'Special Date Reminders',
        );
      }
    } catch (error) {
      if (context.mounted) _error(context, error);
    }
  }
}

class _BucketList extends StatelessWidget {
  const _BucketList({required this.uid, required this.coupleId});
  final String uid, coupleId;
  @override
  Widget build(BuildContext context) {
    final room = _repo(uid, coupleId);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: room.bucketItems(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(child: Text('Unable to load the bucket list.'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final docs = snapshot.data!.docs;
        final complete = docs
            .where((d) => d.data()['completed'] == true)
            .length;
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Our Bucket List',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      Text('$complete of ${docs.length} completed'),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => showOurlyBucketEditor(context, room),
                  icon: const Icon(Icons.add_circle),
                ),
              ],
            ),
            LinearProgressIndicator(
              value: docs.isEmpty ? 0 : complete / docs.length,
            ),
            const SizedBox(height: 14),
            if (docs.isEmpty)
              const _Empty(
                icon: Icons.explore_outlined,
                text: 'Add something you want to experience together.',
              ),
            ...docs.map((doc) {
              final data = doc.data();
              final done = data['completed'] == true;
              return Card(
                child: Column(
                  children: [
                    if ((data['photoUrl'] as String? ?? '').isNotEmpty)
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(12),
                        ),
                        child: Image.network(
                          data['photoUrl'],
                          height: 140,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    CheckboxListTile(
                      value: done,
                      onChanged: (v) => unawaited(
                        _run(
                          context,
                          room.setBucketCompleted(doc.id, v ?? false),
                        ),
                      ),
                      title: Text(
                        data['title'] as String,
                        style: TextStyle(
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      subtitle: Text(
                        '${data['category']} · ${data['description']}',
                      ),
                      secondary: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'edit') {
                            unawaited(
                              showOurlyBucketEditor(context, room, doc: doc),
                            );
                          } else {
                            unawaited(
                              _run(context, room.delete('bucketItems', doc.id)),
                            );
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

Future<void> showOurlyBucketEditor(
  BuildContext context,
  OurlyCoupleActivitiesRepository? room, {
  QueryDocumentSnapshot<Map<String, dynamic>>? doc,
  Map<String, dynamic>? initialData,
  ValueChanged<List<String>>? onAccepted,
  Future<XFile?> Function()? pickImage,
}) async {
  final data = initialData ?? doc?.data();
  var category = OurlyBucketCategory.values.firstWhere(
    (v) => v.name == data?['category'],
    orElse: () => OurlyBucketCategory.other,
  );
  DateTime? target = (data?['targetDate'] as Timestamp?)?.toDate();
  XFile? photo;
  var closing = false;
  final values = await showDialog<List<String>>(
    context: context,
    builder: (dialogContext) => _DialogControllers(
      values: [
        data?['title'] as String? ?? '',
        data?['description'] as String? ?? '',
      ],
      builder: (context, setState, controllers) => AlertDialog(
        title: Text(doc == null ? 'Add bucket-list goal' : 'Edit goal'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controllers[0],
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Goal'),
              ),
              TextField(
                controller: controllers[1],
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
              ),
              DropdownButtonFormField(
                initialValue: category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: OurlyBucketCategory.values
                    .map((v) => DropdownMenuItem(value: v, child: Text(v.name)))
                    .toList(),
                onChanged: (v) => setState(() => category = v!),
              ),
              ListTile(
                title: const Text('Target date (optional)'),
                subtitle: Text(target == null ? 'None' : _date(target!)),
                onTap: () async {
                  final picked = await _pickDate(
                    context,
                    target ?? DateTime.now(),
                  );
                  if (picked != null) setState(() => target = picked);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: Text(photo == null ? 'Add or keep photo' : photo!.name),
                onTap: () async {
                  final picked = pickImage == null
                      ? await ImagePicker().pickImage(
                          source: ImageSource.gallery,
                          maxWidth: 1400,
                          imageQuality: 75,
                        )
                      : await pickImage();
                  if (picked != null && context.mounted) {
                    setState(() => photo = picked);
                  }
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext);
                  },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext, [
                      controllers[0].text,
                      controllers[1].text,
                    ]);
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (values != null) {
    onAccepted?.call(values);
    if (room == null) return;
    try {
      final photoAsset = photo == null
          ? null
          : await OurlyMedia.upload(
              photo!,
              purpose: 'bucket',
              coupleId: room.coupleId,
            );
      await room.saveBucketItem(
        id: doc?.id,
        title: values[0],
        description: values[1],
        category: category,
        targetDate: target,
        photoUrl: photoAsset?.secureUrl,
        photoPublicId: photoAsset?.publicId,
      );
    } catch (error) {
      if (context.mounted) _error(context, error);
    }
  }
}

class _Milestones extends StatelessWidget {
  const _Milestones({required this.uid, required this.coupleId});
  final String uid, coupleId;
  @override
  Widget build(BuildContext context) {
    final room = _repo(uid, coupleId);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: room.couple.snapshots(),
      builder: (context, couple) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: room.milestones(),
        builder: (context, snapshot) {
          if (couple.hasError || snapshot.hasError)
            return const Center(child: Text('Unable to load milestones.'));
          if (!couple.hasData || !snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final start = OurlyRelationship.startDay(couple.data!.data());
          final docs = snapshot.data!.docs;
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Card(
                child: ListTile(
                  leading: const Icon(Icons.favorite_rounded),
                  title: Text(
                    start == null
                        ? 'Relationship start date not confirmed'
                        : '${OurlyRelationship.daysTogether(start)} days together',
                  ),
                  subtitle: Text(
                    start == null
                        ? 'Set it from Special Dates.'
                        : 'Since ${_date(start)}',
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Our Timeline',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    onPressed: () => showOurlyMilestoneEditor(context, room),
                    icon: const Icon(Icons.add_circle),
                  ),
                ],
              ),
              if (docs.isEmpty)
                const _Empty(
                  icon: Icons.auto_awesome_outlined,
                  text: 'Record your first meeting, first date, and favorite moments.',
                ),
              ...docs.map((doc) {
                final data = doc.data();
                final date = (data['date'] as Timestamp).toDate();
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.favorite_border_rounded),
                    title: Text(data['title'] as String),
                    subtitle: Text(
                      '${_date(date)} · ${data['description']}${(data['memoryId'] as String).isEmpty ? '' : '\nLinked memory: ${data['memoryId']}'}',
                    ),
                    isThreeLine: (data['description'] as String).isNotEmpty,
                    onTap: () =>
                        showOurlyMilestoneEditor(context, room, doc: doc),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => unawaited(
                        _run(
                          context,
                          _deleteActivity(room, 'milestones', doc.id),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}

Future<void> showOurlyMilestoneEditor(
  BuildContext context,
  OurlyCoupleActivitiesRepository? room, {
  QueryDocumentSnapshot<Map<String, dynamic>>? doc,
  Map<String, dynamic>? initialData,
  ValueChanged<List<String>>? onAccepted,
}) async {
  final data = initialData ?? doc?.data();
  var type = data?['type'] as String? ?? 'custom';
  var date = (data?['date'] as Timestamp?)?.toDate() ?? DateTime.now();
  var closing = false;
  final values = await showDialog<List<String>>(
    context: context,
    builder: (dialogContext) => _DialogControllers(
      values: [
        data?['title'] as String? ?? '',
        data?['description'] as String? ?? '',
        data?['memoryId'] as String? ?? '',
      ],
      builder: (context, setState, controllers) => AlertDialog(
        title: Text(doc == null ? 'Add milestone' : 'Edit milestone'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controllers[0],
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              DropdownButtonFormField(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Type'),
                items:
                    const ['firstMeeting', 'firstDate', 'anniversary', 'custom']
                        .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                        .toList(),
                onChanged: (v) => setState(() => type = v!),
              ),
              ListTile(
                title: const Text('Date'),
                subtitle: Text(_date(date)),
                onTap: () async {
                  final picked = await _pickDate(context, date);
                  if (picked != null) setState(() => date = picked);
                },
              ),
              TextField(
                controller: controllers[1],
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
              ),
              TextField(
                controller: controllers[2],
                maxLength: 128,
                decoration: const InputDecoration(
                  labelText: 'Existing Memory document ID (optional)',
                  helperText: 'Links to a Memory without copying its photo.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext);
                  },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: closing
                ? null
                : () {
                    setState(() => closing = true);
                    Navigator.pop(dialogContext, [
                      controllers[0].text,
                      controllers[1].text,
                      controllers[2].text,
                    ]);
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (values != null) {
    onAccepted?.call(values);
    if (room == null) return;
    try {
      final id = await room.saveMilestone(
        id: doc?.id,
        title: values[0],
        description: values[1],
        type: type,
        date: date,
        memoryId: values[2].trim(),
      );
      await _scheduleActivityReminder(
        kind: 'milestones',
        id: id,
        coupleId: room.coupleId,
        event: DateTime(date.year, date.month, date.day, 9),
        title: 'Upcoming milestone',
        preference: 'Milestone Reminders',
      );
    } catch (error) {
      if (context.mounted) _error(context, error);
    }
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Icon(icon, size: 42, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 10),
        Text(text, textAlign: TextAlign.center),
      ],
    ),
  );
}
