import '../services/ourly_preferences.dart';

import 'package:flutter/material.dart';

const _pink = Color(0xFFF0558A);
Color get _ink =>
    OurlyPreferences.instance.isDark ? Color(0xFFF8EDF3) : Color(0xFF2E2434);
Color get _muted =>
    OurlyPreferences.instance.isDark ? Color(0xFFC4B5C0) : Color(0xFF8D8190);

/// A lightweight preview shared by the home feed's three collections.
class HomePreviewItem {
  const HomePreviewItem({
    required this.title,
    this.body = '',
    this.time = '',
    this.date,
    this.createdAt,
    this.photoUrl,
    this.videoUrl,
  });

  final String title, body, time;
  final DateTime? date, createdAt;
  final String? photoUrl, videoUrl;
}

/// Keep today's plans, future plans, and plans without a date visible on Home.
List<HomePreviewItem> selectHomePlans(
  List<HomePreviewItem> items,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  final plans = items.where((item) {
    final date = item.date?.toLocal();
    return date == null || !date.isBefore(today);
  }).toList();
  plans.sort((a, b) {
    final aDate = a.date;
    final bDate = b.date;
    if (aDate == null && bDate == null) {
      return (b.createdAt ?? today).compareTo(a.createdAt ?? today);
    }
    if (aDate == null) return 1;
    if (bDate == null) return -1;
    return aDate.compareTo(bDate);
  });
  return plans.take(3).toList();
}

class HomeContentPreviews extends StatelessWidget {
  const HomeContentPreviews({
    super.key,
    required this.plans,
    required this.notes,
    required this.memories,
    required this.onNavigate,
  });

  final Stream<List<HomePreviewItem>> plans, notes, memories;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _PreviewSection(
        title: 'Plans',
        caption: 'Today & upcoming',
        stream: plans,
        icon: Icons.calendar_month_outlined,
        color: _pink,
        background: Color(0xFFFFE6EF),
        emptyText: 'Make time for each other. Add your next plan 💗',
        onTap: () => onNavigate(2),
        isPlans: true,
      ),
      SizedBox(height: 20),
      _PreviewSection(
        title: 'Notes',
        caption: 'Little thoughts, shared with love',
        stream: notes,
        icon: Icons.sticky_note_2_outlined,
        color: Color(0xFFF5B83D),
        background: Color(0xFFFFF3DA),
        emptyText: 'A love note, an idea, a little list. Start one together 💕',
        onTap: () => onNavigate(3),
      ),
      SizedBox(height: 20),
      _PreviewSection(
        title: 'Memories',
        caption: 'Moments worth keeping',
        stream: memories,
        icon: Icons.photo_library_outlined,
        color: Color(0xFF8A7CF0),
        background: Color(0xFFF0E8FF),
        emptyText: 'Your story belongs here. Save your first memory 💗',
        onTap: () => onNavigate(4),
        isMemories: true,
      ),
    ],
  );
}

class _PreviewSection extends StatelessWidget {
  const _PreviewSection({
    required this.title,
    required this.caption,
    required this.stream,
    required this.icon,
    required this.color,
    required this.background,
    required this.emptyText,
    required this.onTap,
    this.isPlans = false,
    this.isMemories = false,
  });

  final String title, caption, emptyText;
  final Stream<List<HomePreviewItem>> stream;
  final IconData icon;
  final Color color, background;
  final VoidCallback onTap;
  final bool isPlans, isMemories;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: OurlyText(
              title,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w900,
                color: _ink,
              ),
            ),
          ),
          TextButton(
            onPressed: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'View all',
                  semanticsLabel: 'View all $title',
                  style: TextStyle(
                    color: _pink,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: _pink, size: 17),
              ],
            ),
          ),
        ],
      ),
      OurlyText(caption, style: TextStyle(fontSize: 12, color: _muted)),
      SizedBox(height: 12),
      StreamBuilder<List<HomePreviewItem>>(
        stream: stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _message(
              'Unable to load ${title.toLowerCase()} right now. '
              'Tap to open $title.',
              action: 'Open $title',
            );
          }
          if (!snapshot.hasData) {
            return Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _pink,
                  ),
                ),
              ),
            );
          }
          final items = isPlans
              ? selectHomePlans(snapshot.data!, DateTime.now())
              : snapshot.data!.take(isMemories ? 6 : 3).toList();
          if (items.isEmpty) return _message(emptyText, action: 'Open $title');
          if (isMemories) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth < 340 ? 2 : 3;
                final width =
                    (constraints.maxWidth - (columns - 1) * 10) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final item in items)
                      SizedBox(width: width, child: _memory(item)),
                  ],
                );
              },
            );
          }
          return Material(
            color: OurlyPreferences.instance.surface,
            borderRadius: BorderRadius.circular(17),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  _row(items[i]),
                  if (i < items.length - 1)
                    Divider(height: 1, indent: 67, color: Color(0xFFF5F0F3)),
                ],
              ],
            ),
          );
        },
      ),
    ],
  );

  Widget _message(String text, {required String action}) => Material(
    color: OurlyPreferences.instance.surface,
    borderRadius: BorderRadius.circular(17),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(icon, color: color, size: 28),
            SizedBox(height: 10),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 13, height: 1.5),
            ),
            SizedBox(height: 8),
            OurlyText(
              action,
              style: TextStyle(
                color: _pink,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _row(HomePreviewItem item) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 43,
            height: 43,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 23),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  isPlans
                      ? _planDate(item.date, time: item.time)
                      : (item.body.isNotEmpty
                            ? item.body
                            : 'A little something for us ♡'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: _muted),
                ),
                if (!isPlans && item.createdAt != null) ...[
                  SizedBox(height: 4),
                  Text(
                    _dateLabel(item.createdAt!.toLocal()),
                    style: TextStyle(fontSize: 10, color: _muted),
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: Color(0xFFA4A3AF), size: 20),
        ],
      ),
    ),
  );

  Widget _memory(HomePreviewItem item) => Material(
    color: OurlyPreferences.instance.surface,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: item.photoUrl?.trim().isNotEmpty == true
                ? Image.network(
                    item.photoUrl!,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => _photoPlaceholder(),
                    loadingBuilder: (context, child, progress) =>
                        progress == null ? child : _photoPlaceholder(),
                  )
                : item.videoUrl?.isNotEmpty == true
                ? ColoredBox(
                    color: background,
                    child: Icon(
                      Icons.play_circle_outline_rounded,
                      color: color,
                      size: 32,
                    ),
                  )
                : _photoPlaceholder(),
          ),
          Padding(
            padding: EdgeInsets.all(9),
            child: Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _photoPlaceholder() => ColoredBox(
    color: background,
    child: Center(child: Icon(Icons.photo_outlined, color: color, size: 30)),
  );
}

String _planDate(DateTime? date, {String time = ''}) {
  if (date == null)
    return time.isEmpty ? 'Date to be decided' : '$time · Date to be decided';
  final local = date.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final label = day == today
      ? 'Today'
      : day == DateTime(today.year, today.month, today.day + 1)
      ? 'Tomorrow'
      : _dateLabel(local);
  if (time.isNotEmpty) return '$label · $time';
  // Older plans may store their time directly in the date timestamp.
  if (local.hour == 0 && local.minute == 0) return label;
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$label · $hour:$minute ${local.hour >= 12 ? 'PM' : 'AM'}';
}

String _dateLabel(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.day}, ${date.year}';
}
