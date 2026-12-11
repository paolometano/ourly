import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

abstract interface class OurlyVoiceRecorderDriver {
  Future<bool> requestPermission();
  Future<void> start(String path);
  Future<String?> stop();
  Future<void> cancel();
  Stream<Amplitude> onAmplitudeChanged(Duration interval);
  Future<void> dispose();
}

class _RecordVoiceRecorderDriver implements OurlyVoiceRecorderDriver {
  _RecordVoiceRecorderDriver() : _recorder = AudioRecorder();
  final AudioRecorder _recorder;

  @override
  Future<bool> requestPermission() => _recorder.hasPermission();

  @override
  Future<void> start(String path) => _recorder.start(
    const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000),
    path: path,
  );

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) =>
      _recorder.onAmplitudeChanged(interval);

  @override
  Future<void> dispose() => _recorder.dispose();
}

class OurlyVoiceRecorder extends StatefulWidget {
  const OurlyVoiceRecorder({
    super.key,
    required this.onSend,
    this.driver,
    this.recordingPathOverride,
  });
  final Future<void> Function(XFile) onSend;
  final OurlyVoiceRecorderDriver? driver;
  final String? recordingPathOverride;

  @override
  State<OurlyVoiceRecorder> createState() => _OurlyVoiceRecorderState();
}

class _OurlyVoiceRecorderState extends State<OurlyVoiceRecorder>
    with WidgetsBindingObserver {
  late final OurlyVoiceRecorderDriver _recorder =
      widget.driver ?? _RecordVoiceRecorderDriver();
  final _preview = AudioPlayer();
  final _levels = <double>[];
  StreamSubscription<dynamic>? _amplitudeSubscription;
  StreamSubscription<PlayerState>? _previewState;
  Timer? _timer;
  bool _recording = false, _busy = false, _locked = false, _previewing = false;
  int _seconds = 0;
  double _dragDistance = 0;
  String? _error, _recordingPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
    _previewState = _preview.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _previewing = state == PlayerState.playing);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_recording && state != AppLifecycleState.resumed) {
      unawaited(_discardRecording('Recording stopped when you left the app.'));
    } else if (state != AppLifecycleState.resumed && _previewing) {
      unawaited(_preview.pause());
    }
  }

  Future<void> _start() async {
    if (_busy || _recording) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _recorder.requestPermission()) {
        throw Exception(
          'Microphone permission was denied. Allow microphone access in Android settings, then retry.',
        );
      }
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        throw Exception('Return to Ourly before starting a recording.');
      }
      await _deleteRecording();
      final path =
          widget.recordingPathOverride ??
          (kIsWeb
              ? 'ourly-voice-${DateTime.now().microsecondsSinceEpoch}.m4a'
              : '${(await getTemporaryDirectory()).path}/ourly-voice-${DateTime.now().microsecondsSinceEpoch}.m4a');
      await _recorder.start(path);
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        await _recorder.cancel();
        return;
      }
      _recordingPath = path;
      _levels.clear();
      _dragDistance = 0;
      _locked = false;
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _amplitudeSubscription = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 160))
          .listen(
            (amplitude) {
              if (!mounted || !_recording) return;
              final level = ((amplitude.max + 60) / 60)
                  .clamp(0.08, 1.0)
                  .toDouble();
              setState(() {
                _levels.add(level);
                if (_levels.length > 32) _levels.removeAt(0);
              });
            },
            onError: (Object error) {
              debugPrint('Ourly recording amplitude updates failed: $error');
            },
          );
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_recording) return;
        setState(() => _seconds++);
        if (_seconds >= 120) unawaited(_stop());
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_busy || !_recording) return;
    _timer?.cancel();
    final amplitudeSubscription = _amplitudeSubscription;
    _amplitudeSubscription = null;
    setState(() {
      _busy = true;
      _recording = false;
      _locked = false;
      _error = null;
    });
    try {
      final path = await _recorder.stop();
      _recordingPath = path;
      if (path == null || _seconds < 1) {
        await _deleteRecording();
        throw Exception('Record at least one second before previewing.');
      }
      _recordingPath = path;
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      unawaited(
        amplitudeSubscription?.cancel().catchError((Object error) {
          debugPrint('Ourly amplitude stream cleanup failed: $error');
        }),
      );
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final path = _recordingPath;
    if (_busy || path == null || _recording) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _preview.stop();
      await widget.onSend(
        XFile(path, name: 'voice-note.m4a', mimeType: 'audio/mp4'),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = 'Unable to send voice note: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePreview() async {
    final path = _recordingPath;
    if (_busy || path == null) return;
    try {
      if (_previewing) {
        await _preview.pause();
      } else {
        await _preview.play(kIsWeb ? UrlSource(path) : DeviceFileSource(path));
      }
    } catch (error) {
      if (mounted)
        setState(() => _error = 'Unable to preview recording: $error');
    }
  }

  Future<void> _discardRecording([String? message]) async {
    _timer?.cancel();
    final amplitudeSubscription = _amplitudeSubscription;
    _amplitudeSubscription = null;
    try {
      if (_recording) await _recorder.cancel();
    } catch (error) {
      debugPrint('Ourly recording cancellation failed: $error');
    }
    unawaited(
      amplitudeSubscription?.cancel().catchError((Object error) {
        debugPrint('Ourly amplitude stream cleanup failed: $error');
      }),
    );
    _recording = false;
    _locked = false;
    if (mounted) {
      setState(() {
        _levels.clear();
        _seconds = 0;
        _error = message;
      });
    }
    await _deleteRecording();
    if (mounted && message == null) Navigator.pop(context);
  }

  Future<void> _deleteRecording() async {
    final path = _recordingPath;
    _recordingPath = null;
    if (path == null || kIsWeb) return;
    try {
      await File(path).delete();
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2) {
        debugPrint('Ourly temporary voice recording cleanup failed: $error');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_amplitudeSubscription?.cancel());
    unawaited(_previewState?.cancel());
    unawaited(_preview.dispose());
    unawaited(() async {
      try {
        if (_recording) await _recorder.cancel();
      } finally {
        await _recorder.dispose();
        await _deleteRecording();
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
          Icon(
            Icons.mic_rounded,
            color: Theme.of(context).colorScheme.primary,
            size: 42,
          ),
          const SizedBox(height: 12),
          Text(
            _recording
                ? 'Recording · ${_seconds}s / 120s'
                : _recordingPath == null
                ? 'Voice note'
                : 'Preview · ${_seconds}s',
          ),
          if (_recording) ...[
            const SizedBox(height: 18),
            GestureDetector(
              key: const ValueKey('voice-recording-slide-cancel'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: _locked
                  ? null
                  : (details) {
                      setState(
                        () => _dragDistance = math.min(
                          0,
                          _dragDistance + details.delta.dx,
                        ),
                      );
                    },
              onHorizontalDragEnd: _locked
                  ? null
                  : (_) {
                      if (_dragDistance < -80) {
                        unawaited(_discardRecording());
                      } else {
                        setState(() => _dragDistance = 0);
                      }
                    },
              child: Row(
                children: [
                  IconButton(
                    tooltip: _locked ? 'Unlock recording' : 'Lock recording',
                    onPressed: () => setState(() => _locked = !_locked),
                    icon: Icon(
                      _locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    ),
                  ),
                  Expanded(
                    child: _RecordingWaveform(
                      levels: _levels,
                      label: _locked ? 'Recording locked' : '← Slide to cancel',
                    ),
                  ),
                ],
              ),
            ),
          ] else if (_recordingPath != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: _RecordingWaveform(
                levels: _levels,
                label: 'Recorded audio',
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          const SizedBox(height: 16),
          if (!_recording && _recordingPath == null && _error == null)
            FilledButton.icon(
              onPressed: null,
              icon: const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              label: const Text('Starting recording...'),
            )
          else if (!_recording && _recordingPath == null)
            FilledButton.icon(
              onPressed: _busy ? null : _start,
              icon: const Icon(Icons.mic_rounded),
              label: Text(_busy ? 'Please wait...' : 'Try again'),
            )
          else if (_recording)
            FilledButton.icon(
              onPressed: _busy ? null : _stop,
              icon: const Icon(Icons.stop_rounded),
              label: Text(_busy ? 'Please wait...' : 'Stop & preview'),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _togglePreview,
                  icon: Icon(
                    _previewing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  label: Text(_previewing ? 'Pause' : 'Preview'),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                  label: Text(_busy ? 'Sending...' : 'Send'),
                ),
              ],
            ),
          TextButton(
            onPressed: _busy ? null : () => unawaited(_discardRecording()),
            child: Text(_recordingPath == null ? 'Cancel' : 'Discard'),
          ),
        ],
      ),
    ),
  );
}

class _RecordingWaveform extends StatelessWidget {
  const _RecordingWaveform({required this.levels, required this.label});
  final List<double> levels;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SizedBox(
        height: 36,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(32, (index) {
            final offset = 32 - levels.length;
            final levelIndex = index - offset;
            final level = levelIndex >= 0 && levelIndex < levels.length
                ? levels[levelIndex]
                : 0.12;
            return Container(
              width: 3,
              height: 6 + level * 28,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.45 + level * 0.55),
                borderRadius: BorderRadius.circular(4),
              ),
            );
          }),
        ),
      ),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}
