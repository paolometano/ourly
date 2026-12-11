import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ourly_relationship.dart';

/// Refresh at Manila midnight, including when resuming after midnight.
class OurlyDaysTogether extends StatefulWidget {
  const OurlyDaysTogether({super.key, required this.since, this.style});
  final DateTime? since;
  final TextStyle? style;

  @override
  State<OurlyDaysTogether> createState() => _OurlyDaysTogetherState();
}

class _OurlyDaysTogetherState extends State<OurlyDaysTogether>
    with WidgetsBindingObserver {
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    _midnight?.cancel();
    final now = DateTime.now().toUtc();
    final tomorrow = OurlyRelationship.manilaDay(now)
        .add(const Duration(days: 1));
    _midnight = Timer(
      tomorrow.subtract(const Duration(hours: 8)).difference(now),
      () {
        if (mounted) {
          setState(() {});
          _schedule();
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {});
      _schedule();
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    widget.since == null
        ? 'Set date'
        : '${OurlyRelationship.daysTogether(widget.since!)}',
    style: widget.style,
  );
}
