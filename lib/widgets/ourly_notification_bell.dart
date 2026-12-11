import 'package:flutter/material.dart';

import '../services/ourly_notifications.dart';

class OurlyNotificationBell extends StatelessWidget {
  const OurlyNotificationBell({
    super.key,
    required this.onPressed,
    this.color,
  });

  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<int>(
        valueListenable: OurlyNotifications.instance.unreadCount,
        builder: (context, count, _) {
          final label = unreadNotificationBadgeLabel(count);
          return IconButton(
            tooltip: 'Notifications',
            onPressed: onPressed,
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  Icons.notifications_none_rounded,
                  color: color,
                  size: 27,
                ),
                if (label != null)
                  Positioned(
                    top: -7,
                    right: -9,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 17,
                        minHeight: 17,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: const BoxDecoration(
                        color: Color(0xFFE53935),
                        shape: BoxShape.rectangle,
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      );
}
