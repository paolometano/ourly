import 'package:flutter/material.dart';

import 'ourly_home_anniversary.dart';

class OurlyHomeGreetingSection extends StatelessWidget {
  const OurlyHomeGreetingSection({
    super.key,
    required this.greeting,
    required this.name,
    required this.userAvatar,
    required this.partnerAvatar,
    required this.since,
    required this.darkMode,
    required this.textColor,
    this.onActivities,
    this.nextCelebration,
    this.distanceSection,
    this.showAnniversary = true,
  });

  final String greeting;
  final String name;
  final Widget userAvatar;
  final Widget partnerAvatar;
  final DateTime? since;
  final bool darkMode;
  final Color textColor;
  final VoidCallback? onActivities;
  final Widget? nextCelebration;
  final Widget? distanceSection;
  final bool showAnniversary;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [colors.primaryContainer, colors.primaryContainer],
            ),
            borderRadius: BorderRadius.circular(26),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$greeting$name! ☀️',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Another day with you ♥',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 88,
                height: 64,
                child: Stack(
                  children: [
                    Positioned(left: 0, child: userAvatar),
                    Positioned(right: 0, child: partnerAvatar),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (showAnniversary) ...[
          const SizedBox(height: 12),
          OurlyHomeAnniversary(
            since: since,
            darkMode: darkMode,
            onActivities: onActivities,
            distanceSection: distanceSection,
          ),
        ],
      ],
    );
  }
}
