import 'package:flutter/material.dart';

import '../services/ourly_relationship.dart';
import 'ourly_days_together.dart';

class OurlyHomeAnniversary extends StatelessWidget {
  const OurlyHomeAnniversary({
    super.key,
    required this.since,
    this.darkMode = false,
    this.onActivities,
    this.distanceSection,
  });

  final DateTime? since;
  final bool darkMode;
  final VoidCallback? onActivities;
  final Widget? distanceSection;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .97, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, scale, child) => Opacity(
        opacity: ((scale - .97) / .03).clamp(0.0, 1.0),
        child: Transform.scale(scale: scale, child: child),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [colors.primaryContainer, colors.surface],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: colors.primary.withValues(alpha: darkMode ? .16 : .10),
          ),
          boxShadow: [
            BoxShadow(
              color: colors.primary.withValues(alpha: .07),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(
                    Icons.favorite_rounded,
                    color: colors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Days Together',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: darkMode
                              ? const Color(0xFFF8EDF3)
                              : const Color(0xFF2E2434),
                        ),
                      ),
                      if (since != null)
                        Text(
                          OurlyRelationship.duration(since!).label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: OurlyDaysTogether(
                      since: since,
                      style: TextStyle(
                        color: colors.primary,
                        fontSize: 28,
                        height: 1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (distanceSection != null) ...[
              const Divider(height: 18),
              KeyedSubtree(
                key: const Key('home-distance-section'),
                child: distanceSection!,
              ),
            ],
            if (onActivities != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: onActivities,
                    icon: const Icon(Icons.celebration_outlined, size: 18),
                    label: const Text('Activities'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class OurlyHomeMetricPair extends StatelessWidget {
  const OurlyHomeMetricPair({
    super.key,
    required this.daysTogether,
    required this.nextMonthsary,
  });

  final Widget daysTogether;
  final Widget nextMonthsary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final days = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 146),
        child: daysTogether,
      );
      final monthsary = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 146),
        child: nextMonthsary,
      );
      if (constraints.maxWidth < 330) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [days, const SizedBox(height: 10), monthsary],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: days),
            const SizedBox(width: 10),
            Expanded(child: monthsary),
          ],
        ),
      );
    },
  );
}
