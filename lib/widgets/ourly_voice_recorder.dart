import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class OurlyVoiceRecorder extends StatefulWidget {
  const OurlyVoiceRecorder({super.key, required this.onSend});
  final Future<void> Function(XFile) onSend;
  @override
  State<OurlyVoiceRecorder> createState() => _OurlyVoiceRecorderState();
}

class _OurlyVoiceRecorderState extends State<OurlyVoiceRecorder>
    with WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  bool _recording = false, _busy = false;
  int _seconds = 0;
  String? _error;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_recording && state != AppLifecycleState.resumed) {
      _timer?.cancel();
      unawaited(_recorder.cancel());
      if (mounted)
        setState(() {
          _recording = false;
          _error = 'Recording stopped when you left the app.';
        });
    }
  }

  Future<void> _start() async {
    if (_busy || _recording) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _recorder.hasPermission())
        throw Exception('Allow microphone access to record a voice note.');
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        throw Exception('Return to Ourly before starting a recording.');
      }
      final path = kIsWeb
          ? 'ourly-voice.m4a'
          : '${(await getTemporaryDirectory()).path}/ourly-voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000),
        path: path,
      );
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        await _recorder.cancel();
        return;
      }
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _seconds++);
        if (_seconds >= 120) unawaited(_send());
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_busy || !_recording) return;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _recording = false;
    });
    String? path;
    try {
      path = await _recorder.stop();
      if (path == null || _seconds < 1)
        throw Exception('Record at least one second before sending.');
      await widget.onSend(
        XFile(path, name: 'voice-note.m4a', mimeType: 'audio/mp4'),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = 'Unable to send voice note: $error');
    } finally {
      if (path != null && !kIsWeb) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(() async {
      try {
        if (_recording) await _recorder.cancel();
      } finally {
        await _recorder.dispose();
      }
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.mic_rounded, color: Color(0xFFF0558A), size: 42),
          const SizedBox(height: 12),
          Text(_recording ? 'Recording · ${_seconds}s / 120s' : 'Voice note'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : _recording
                ? _send
                : _start,
            icon: Icon(_recording ? Icons.send_rounded : Icons.mic_rounded),
            label: Text(
              _busy
                  ? 'Please wait...'
                  : _recording
                  ? 'Stop & send'
                  : 'Start recording',
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ),
  );
}
