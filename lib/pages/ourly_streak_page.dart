import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ourly_streak_service.dart';
import '../widgets/ourly_avatar.dart';
import '../widgets/ourly_streak_card.dart';

class OurlyStreakPage extends StatefulWidget {
  const OurlyStreakPage({
    super.key,
    required this.uid,
    required this.coupleId,
    this.partnerUid,
  });
  final String uid, coupleId;
  final String? partnerUid;
  @override
  State<OurlyStreakPage> createState() => _OurlyStreakPageState();
}

class _OurlyStreakPageState extends State<OurlyStreakPage> {
  final _service = OurlyStreakService.instance;
  bool _restoring = false;
  bool _checkingMilestone = false;
  int? _celebrating;

  @override
  void initState() {
    super.initState();
    unawaited(_service.refreshCalendar(widget.coupleId));
  }

  @override
  void didUpdateWidget(covariant OurlyStreakPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coupleId != widget.coupleId) {
      unawaited(_service.refreshCalendar(widget.coupleId));
    }
  }

  Future<void> _restore() async {
    if (_restoring) return;
    setState(() => _restoring = true);
    try {
      await _service.restore(widget.coupleId);
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Streak restored 🔥')));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$error'.replaceFirst('Bad state: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _showMilestoneOnce(int? milestone) async {
    if (milestone == null || _celebrating == milestone || _checkingMilestone)
      return;
    _checkingMilestone = true;
    final preferences = await SharedPreferences.getInstance();
    final key = 'streakMilestone.${widget.coupleId}.$milestone';
    if (preferences.getBool(key) == true || !mounted) {
      _checkingMilestone = false;
      return;
    }
    await preferences.setBool(key, true);
    if (mounted)
      setState(() {
        _celebrating = milestone;
        _checkingMilestone = false;
      });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Our Streak')),
    body: StreamBuilder<OurlyStreak>(
      stream: widget.partnerUid == null
          ? null
          : _service.watch(widget.coupleId),
      builder: (context, snapshot) {
        if (widget.partnerUid == null) {
          return const _StreakState(
            icon: Icons.favorite_border,
            title: 'Connect with your partner',
            message: 'Your couple streak starts after you are paired.',
          );
        }
        if (snapshot.hasError) {
          final denied =
              snapshot.error is FirebaseException &&
              (snapshot.error as FirebaseException).code == 'permission-denied';
          return _StreakState(
            icon: denied ? Icons.lock_outline : Icons.cloud_off_outlined,
            title: denied
                ? 'Streak permission unavailable'
                : 'Unable to load streak',
            message: denied
                ? 'Your account cannot read this couple streak right now.'
                : 'Check your connection and try again.',
          );
        }
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final streak = snapshot.data!;
        unawaited(_showMilestoneOnce(streak.latestMilestone));
        final mine = streak.activeToday(widget.uid);
        final partner =
            widget.partnerUid != null && streak.activeToday(widget.partnerUid!);
        final secured = mine && partner;
        final next = _nextMilestone(streak.current);
        final progress = next == null
            ? 1.0
            : (streak.current / next).clamp(0.0, 1.0);
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primaryContainer,
                    Theme.of(context).colorScheme.surface,
                  ],
                ),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                children: [
                  OurlyStreakFlame(days: streak.current, size: 108),
                  const SizedBox(height: 10),
                  Text(
                    '${streak.current}',
                    style: TextStyle(
                      fontSize: 52,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  Text(
                    streak.current == 1 ? 'day streak' : 'days',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _PartnerState(
                        uid: widget.uid,
                        coupleId: widget.coupleId,
                        label: 'You',
                        active: mine,
                      ),
                      Container(
                        width: 48,
                        height: 2,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: secured
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                      ),
                      _PartnerState(
                        uid: widget.partnerUid,
                        coupleId: widget.coupleId,
                        label: 'Partner',
                        active: partner,
                      ),
                    ],
                  ),
                  const SizedBox(height: 15),
                  Text(
                    secured
                        ? "Today's streak secured"
                        : mine
                        ? 'Waiting for your partner'
                        : 'Share something with your partner today',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
            if (_celebrating != null) ...[
              const SizedBox(height: 14),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .7, end: 1),
                duration: const Duration(milliseconds: 650),
                curve: Curves.elasticOut,
                builder: (context, value, child) =>
                    Transform.scale(scale: value, child: child),
                child: Card(
                  child: ListTile(
                    leading: const Text('🎉', style: TextStyle(fontSize: 28)),
                    title: Text('$_celebrating-day milestone!'),
                    subtitle: const Text(
                      'You both made this Ourly moment happen.',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _celebrating = null),
                    ),
                  ),
                ),
              ),
            ],
            if (streak.pendingMissedDate != null) ...[
              const SizedBox(height: 14),
              _RestoreCard(
                streak: streak,
                uid: widget.uid,
                restoring: _restoring,
                onRestore: _restore,
              ),
            ],
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Streak Restores',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${streak.restoresRemainingFor(widget.uid)} of 5 remaining this month',
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: List.generate(
                        5,
                        (index) => Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: Icon(
                            index < streak.restoresRemainingFor(widget.uid)
                                ? Icons.local_fire_department_rounded
                                : Icons.local_fire_department_outlined,
                            color: index < streak.restoresRemainingFor(widget.uid)
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      streak.restoresRemainingFor(widget.uid) == 0
                          ? "You've used all 5 restores for this month. 5 restores are available again next month."
                          : 'Unused restores refresh to 5 next month.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Longest streak',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          '${streak.longest} days',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Text(
                      next == null
                          ? 'All milestones reached'
                          : 'Next milestone: $next days',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progress,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    if (streak.startedAt != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        'Started ${_date(streak.startedAt!)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  int? _nextMilestone(int days) {
    for (final milestone in const [3, 7, 14, 30, 50, 100, 365]) {
      if (days < milestone) return milestone;
    }
    return null;
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
}

class _PartnerState extends StatelessWidget {
  const _PartnerState({
    required this.uid,
    required this.coupleId,
    required this.label,
    required this.active,
  });
  final String? uid;
  final String coupleId, label;
  final bool active;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Stack(
        clipBehavior: Clip.none,
        children: [
          uid == null
              ? const CircleAvatar(
                  radius: 27,
                  child: Icon(Icons.person_outline),
                )
              : OurlyAvatar(uid: uid!, coupleId: coupleId, radius: 27),
          Positioned(
            right: -3,
            bottom: -3,
            child: CircleAvatar(
              radius: 10,
              backgroundColor: active
                  ? const Color(0xFF2FB96E)
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Icon(
                active ? Icons.check : Icons.circle_outlined,
                color: active
                    ? Colors.white
                    : Theme.of(context).colorScheme.outline,
                size: 14,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  );
}

class _StreakState extends StatelessWidget {
  const _StreakState({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title, message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

class _RestoreCard extends StatelessWidget {
  const _RestoreCard({
    required this.streak,
    required this.uid,
    required this.restoring,
    required this.onRestore,
  });
  final OurlyStreak streak;
  final String uid;
  final bool restoring;
  final VoidCallback onRestore;
  @override
  Widget build(BuildContext context) {
    final eligible = streak.canRestoreFor(uid);
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer
          .withValues(alpha: .55),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your ${streak.current}-day streak ended on ${streak.pendingMissedDate}.',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 5),
            Text(
              eligible
                  ? 'Restore before ${streak.restoreExpiresAt?.toLocal()}.'
                  : streak.restoresRemainingFor(uid) == 0
                  ? "You've used all 5 restores for this month."
                  : 'The restore window has expired.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: eligible && !restoring ? onRestore : null,
              icon: const Icon(Icons.restore),
              label: Text(restoring ? 'Restoring…' : 'Restore streak'),
            ),
            const SizedBox(height: 5),
            const Text(
              'Uses 1 of your 5 monthly restores',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
