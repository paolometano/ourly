import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/ourly_streak_service.dart';

class OurlyStreakCard extends StatelessWidget {
  const OurlyStreakCard({
    super.key,
    required this.uid,
    required this.coupleId,
    required this.partnerUid,
    required this.onTap,
    this.streakStream,
  });

  final String uid, coupleId;
  final String? partnerUid;
  final VoidCallback onTap;
  final Stream<OurlyStreak>? streakStream;
  @override
  Widget build(BuildContext context) => StreamBuilder<OurlyStreak>(
    stream: partnerUid == null
        ? null
        : streakStream ?? OurlyStreakService.instance.watch(coupleId),
    builder: (context, snapshot) {
      final streak = snapshot.data ?? const OurlyStreak();
      final mine = streak.activeToday(uid);
      final partner = partnerUid != null && streak.activeToday(partnerUid!);
      final status = partnerUid == null
          ? 'Connect with your partner to start a streak'
          : snapshot.connectionState == ConnectionState.waiting
          ? 'Loading your streak…'
          : snapshot.hasError
          ? _streakErrorMessage(snapshot.error)
          : mine && partner
          ? 'You both kept it going today'
          : mine
          ? 'Waiting for your partner today'
          : partner
          ? 'Your partner kept it going today'
          : 'Send something today to keep your streak';
      return Card(
        key: const Key('ourly-streak-card'),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                OurlyStreakFlame(days: streak.current, size: 44),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${streak.current} ${streak.current == 1 ? 'day streak' : 'day streak'}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class OurlyStreakBadge extends StatelessWidget {
  const OurlyStreakBadge({
    super.key,
    required this.coupleId,
    required this.partnerUid,
    required this.onTap,
    this.streakStream,
  });

  final String coupleId;
  final String? partnerUid;
  final VoidCallback onTap;
  final Stream<OurlyStreak>? streakStream;

  @override
  Widget build(BuildContext context) => StreamBuilder<OurlyStreak>(
    stream: partnerUid == null
        ? null
        : streakStream ?? OurlyStreakService.instance.watch(coupleId),
    builder: (context, snapshot) {
      final days = snapshot.data?.current ?? 0;
      final label = partnerUid == null
          ? 'Streak unavailable until paired'
          : snapshot.hasError
          ? _streakErrorMessage(snapshot.error)
          : snapshot.connectionState == ConnectionState.waiting
          ? 'Loading streak'
          : '$days day streak';
      return Tooltip(
        message: label,
        child: Material(
          color: Theme.of(context).colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: const Key('ourly-streak-badge'),
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_fire_department_rounded,
                    color: snapshot.hasError
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                    size: 19,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    snapshot.connectionState == ConnectionState.waiting
                        ? '…'
                        : '$days',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

String _streakErrorMessage(Object? error) {
  if (error is FirebaseException && error.code == 'permission-denied') {
    return 'Streak permission is unavailable';
  }
  return 'Streak unavailable — check your connection';
}

class OurlyStreakFlame extends StatefulWidget {
  const OurlyStreakFlame({super.key, required this.days, this.size = 64});
  final int days;
  final double size;
  @override
  State<OurlyStreakFlame> createState() => _OurlyStreakFlameState();
}

class _OurlyStreakFlameState extends State<OurlyStreakFlame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    final color = days == 0
        ? Theme.of(context).colorScheme.outline
        : days < 7
        ? const Color(0xFFFF769F)
        : days < 30
        ? const Color(0xFFF22E72)
        : days < 100
        ? const Color(0xFFB72AF0)
        : const Color(0xFFFFA000);
    final animate = days >= 7;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Transform.scale(
        scale: animate ? .96 + _controller.value * .08 : 1,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: days >= 30
                ? LinearGradient(
                    colors: [
                      color.withValues(alpha: .22),
                      color.withValues(alpha: .06),
                    ],
                  )
                : null,
            boxShadow: days >= 14
                ? [
                    BoxShadow(
                      color: color.withValues(
                        alpha: .35 + _controller.value * .2,
                      ),
                      blurRadius: 12 + _controller.value * 8,
                    ),
                  ]
                : null,
          ),
          child: Icon(
            days == 0
                ? Icons.local_fire_department_outlined
                : Icons.local_fire_department_rounded,
            color: color,
            size: widget.size * .78,
          ),
        ),
      ),
    );
  }
}
