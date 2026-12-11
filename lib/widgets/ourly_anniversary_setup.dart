import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/ourly_relationship.dart';

class OurlyAnniversarySetup extends StatefulWidget {
  const OurlyAnniversarySetup({
    super.key,
    required this.uid,
    required this.coupleId,
    this.editing = false,
  });
  final String uid, coupleId;
  final bool editing;
  @override
  State<OurlyAnniversarySetup> createState() => _OurlyAnniversarySetupState();
}

class _OurlyAnniversarySetupState extends State<OurlyAnniversarySetup> {
  Map<String, dynamic>? _original;
  DateTime? _selected;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reloadSavedDate = false}) async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('couples')
          .doc(widget.coupleId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _original = snapshot.data();
        _selected = widget.editing || reloadSavedDate
            ? OurlyRelationship.startDay(_original)
            : null;
        _error = _original == null ? 'Your shared space is unavailable.' : null;
      });
    } catch (error, stack) {
      debugPrint(
        'Unable to load anniversary for ${widget.coupleId}: $error\n$stack',
      );
      if (mounted)
        setState(
          () => _error =
              'Unable to load your anniversary. Check your connection.',
        );
    }
  }

  Future<void> _pick() async {
    final today = OurlyRelationship.manilaDay(DateTime.now());
    final initial = _selected;
    final selected = await showDatePicker(
      context: context,
      helpText: 'Relationship Start Date',
      initialDate: initial == null || !initial.isAfter(today)
          ? initial ?? today
          : today,
      firstDate: DateTime(1900),
      lastDate: DateTime(today.year, today.month, today.day),
    );
    if (mounted && selected != null) setState(() => _selected = selected);
  }

  Future<void> _save() async {
    if (_saving || _selected == null || _original == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await OurlyRelationship.save(
        coupleId: widget.coupleId,
        uid: widget.uid,
        day: _selected!,
        original: _original!,
      );
      if (mounted && widget.editing) Navigator.pop(context);
    } catch (error, stack) {
      debugPrint(
        'Unable to save anniversary for ${widget.coupleId}: $error\n$stack',
      );
      if (mounted) {
        final errorText = error.toString();
        final message =
            error is FirebaseException && error.code == 'permission-denied'
            ? 'We couldn’t save your shared anniversary. Please check that both accounts are still paired, then retry. If this continues, contact support.'
            : error is FirebaseException &&
                  (error.code == 'unavailable' ||
                      error.code == 'network-request-failed' ||
                      error.code == 'deadline-exceeded')
            ? 'We couldn’t reach Ourly to save this date. Check your connection and retry.'
            : errorText.contains('Your partner updated this date')
            ? 'Your partner saved a newer date. Reload the saved date to review it before saving again.'
            : 'We couldn’t save your anniversary. Your selected date is still here; please retry.';
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Relationship Start Date'),
      automaticallyImplyLeading: widget.editing,
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            children: [
              Icon(
                Icons.favorite_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 80,
              ),
              const SizedBox(height: 24),
              const Text(
                'When did your story begin?',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              const Text(
                'Choose the date you officially became a couple. This anniversary is shared with your partner. Please confirm any previously saved date.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              OutlinedButton.icon(
                onPressed: _saving || _original == null ? null : _pick,
                icon: const Icon(Icons.calendar_month),
                label: Text(
                  _selected == null
                      ? 'Choose your anniversary'
                      : MaterialLocalizations.of(context)
                            .formatFullDate(_selected!),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_error != null)
                TextButton(
                  onPressed: _saving
                      ? null
                      : () {
                          setState(() {
                            _original = null;
                            _error = null;
                          });
                          _load(reloadSavedDate: true);
                        },
                  child: const Text('Reload saved date'),
                ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF86B0), Color(0xFFF0457F)],
                  ),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: TextButton(
                  onPressed: _saving || _original == null || _selected == null
                      ? null
                      : _save,
                  child: Text(
                    _saving
                        ? 'Saving...'
                        : widget.editing
                        ? 'Save anniversary'
                        : 'Save and Continue',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
              if (_original == null && _error == null)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: CircularProgressIndicator(),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
