import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/ourly_account.dart';
import '../services/ourly_media.dart';
import '../services/ourly_relationship.dart';
import 'ourly_avatar.dart';

class OurlyProfileEditor extends StatefulWidget {
  const OurlyProfileEditor({super.key, required this.uid});
  final String uid;
  @override
  State<OurlyProfileEditor> createState() => _OurlyProfileEditorState();
}

class _OurlyProfileEditorState extends State<OurlyProfileEditor> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _video = TextEditingController();
  bool _loading = true, _saving = false;
  XFile? _photo;
  String? _error;
  String? _coupleId;
  DateTime? _relationshipStart;
  bool _relationshipChanged = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data =
          (await FirebaseFirestore.instance
                  .collection('users')
                  .doc(widget.uid)
                  .get())
              .data();
      if (!mounted) return;
      _name.text =
          data?['name'] as String? ??
          FirebaseAuth.instance.currentUser?.displayName ??
          '';
      _phone.text = data?['phone'] as String? ?? '';
      _video.text = data?['videoCallUrl'] as String? ?? '';
      _coupleId = data?['coupleId'] as String?;
      if (_coupleId != null) {
        final couple = await FirebaseFirestore.instance
            .collection('couples')
            .doc(_coupleId)
            .get();
        _relationshipStart = OurlyRelationship.startDay(couple.data());
      }
    } catch (_) {
      _error = 'Unable to load your profile. Please reopen and try again.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _video.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        imageQuality: 80,
      );
      if (mounted && photo != null) setState(() => _photo = photo);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to select a photo.');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final video = _video.text.trim();
    if (name.isEmpty ||
        name.length > 60 ||
        (phone.isNotEmpty &&
            !RegExp(r'^\+?[0-9 ()-]{6,24}$').hasMatch(phone)) ||
        (video.isNotEmpty &&
            (Uri.tryParse(video)?.scheme != 'https' ||
                Uri.tryParse(video)?.host.isEmpty != false))) {
      setState(
        () => _error =
            'Enter a name, a valid phone number, and an HTTPS video link.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final url = _photo == null ? null : await OurlyMedia.upload(_photo!);
      await user.updateDisplayName(name);
      if (url != null) await user.updatePhotoURL(url);
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(db.collection('users').doc(widget.uid), {
        'name': name,
        'phone': phone,
        'videoCallUrl': video,
        'photoUrl': ?url,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (_relationshipChanged &&
          _coupleId != null &&
          _relationshipStart != null) {
        batch.update(db.collection('couples').doc(_coupleId), {
          'relationshipStartDate': OurlyRelationship.timestampForDay(
            _relationshipStart!,
          ),
        });
      }
      await batch.commit();
      // Firebase replaces currentUser after profile updates. The original
      // User object can still contain the previous display name/photo.
      await OurlyAccount.syncProfile(FirebaseAuth.instance.currentUser ?? user);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      debugPrint('Ourly profile save failed: $error');
      if (mounted)
        setState(
          () => _error = 'Unable to save your profile. Check your connection and try again.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit Profile')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Center(child: OurlyAvatar(uid: widget.uid, radius: 48)),
              TextButton.icon(
                onPressed: _saving ? null : _pick,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(
                  _photo == null ? 'Change photo' : 'New photo selected',
                ),
              ),
              const SizedBox(height: 16),
              if (_coupleId != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Relationship Start Date'),
                  subtitle: Text(
                    _relationshipStart == null
                        ? 'Choose your anniversary · shared with your partner'
                        : MaterialLocalizations.of(context)
                              .formatMediumDate(_relationshipStart!),
                  ),
                  trailing: const Icon(Icons.calendar_month_outlined),
                  onTap: _saving
                      ? null
                      : () async {
                          final today = OurlyRelationship.manilaDay(
                            DateTime.now(),
                          );
                          final selected = await showDatePicker(
                            context: context,
                            helpText: 'Relationship Start Date',
                            initialDate:
                                _relationshipStart == null ||
                                    _relationshipStart!.isAfter(today)
                                ? today
                                : _relationshipStart,
                            firstDate: DateTime(1900),
                            lastDate: DateTime(
                              today.year,
                              today.month,
                              today.day,
                            ),
                          );
                          if (mounted && selected != null)
                            setState(() {
                              _relationshipStart = selected;
                              _relationshipChanged = true;
                            });
                        },
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _name,
                maxLength: 60,
                decoration: const InputDecoration(labelText: 'Your name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  helperText: 'Optional · shared with your partner for calls',
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _video,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Video call link',
                  helperText:
                      'Optional · HTTPS meeting link shared with your partner',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving || _error?.contains('reopen') == true
                    ? null
                    : _save,
                child: Text(_saving ? 'Saving...' : 'Save'),
              ),
            ],
          ),
  );
}
