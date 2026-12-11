import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'ourly_photo_viewport.dart';

class OurlyMediaMessage extends StatefulWidget {
  const OurlyMediaMessage({
    super.key,
    required this.url,
    required this.type,
    this.isSticker = false,
  });
  final String url, type;
  final bool isSticker;
  @override
  State<OurlyMediaMessage> createState() => _OurlyMediaMessageState();
}

class _OurlyMediaMessageState extends State<OurlyMediaMessage>
    with WidgetsBindingObserver {
  AudioPlayer? _audio;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _playing = false, _busy = false;
  int _imageAttempt = 0;
  Duration _position = Duration.zero, _duration = Duration.zero;
  int _speedIndex = 0;
  static const _speeds = [1.0, 1.5, 2.0];
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _playing) {
      unawaited(_audio?.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_audio?.dispose());
    super.dispose();
  }

  Future<void> _initializePlayer() async {
    final audio = AudioPlayer();
    _audio = audio;
    _subscriptions.addAll([
      audio.onPlayerStateChanged.listen((value) {
        if (mounted) setState(() => _playing = value == PlayerState.playing);
      }),
      audio.onPositionChanged.listen((value) {
        if (mounted) setState(() => _position = value);
      }),
      audio.onDurationChanged.listen((value) {
        if (mounted) setState(() => _duration = value);
      }),
      audio.onPlayerComplete.listen((_) {
        if (mounted) {
          setState(() {
            _playing = false;
            _position = Duration.zero;
          });
        }
      }),
    ]);
  }

  Future<void> _toggleAudio() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_audio == null) {
        await _initializePlayer();
      }
      if (_playing) {
        await _audio!.pause();
      } else {
        await _audio!.setPlaybackRate(_speeds[_speedIndex]);
        await _audio!.play(UrlSource(widget.url));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to play this voice note.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setSpeed() async {
    final next = (_speedIndex + 1) % _speeds.length;
    try {
      if (_audio != null) await _audio!.setPlaybackRate(_speeds[next]);
      if (mounted) setState(() => _speedIndex = next);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to change playback speed.');
    }
  }

  String _formatDuration(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    if (widget.type == 'audio') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: _playing ? 'Pause voice note' : 'Play voice note',
                onPressed: _busy ? null : _toggleAudio,
                icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PlaybackWaveform(
                      position: _position,
                      duration: _duration,
                      onSeek: (value) => _audio?.seek(value),
                    ),
                    Text(
                      '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _setSpeed,
                child: Text('${_speeds[_speedIndex]}x'),
              ),
            ],
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      );
    }
    if (widget.type == 'video') {
      return TextButton.icon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => OurlyVideoPage(url: widget.url)),
        ),
        icon: const Icon(Icons.play_circle_fill_rounded, size: 40),
        label: const Text('Play video'),
      );
    }
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
            ),
            body: OurlyPhotoViewport(image: NetworkImage(widget.url)),
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.isSticker ? 0 : 12),
        child: Image.network(
          widget.url,
          key: ValueKey(_imageAttempt),
          width: widget.isSticker ? 170 : 230,
          height: widget.isSticker ? 170 : 180,
          fit: widget.isSticker ? BoxFit.contain : BoxFit.cover,
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : const SizedBox(
                  width: 180,
                  height: 120,
                  child: Center(child: CircularProgressIndicator()),
                ),
          errorBuilder: (_, _, _) => Padding(
            padding: const EdgeInsets.all(12),
            child: IconButton(
              tooltip: 'Retry media',
              onPressed: () => setState(() => _imageAttempt++),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaybackWaveform extends StatelessWidget {
  const _PlaybackWaveform({
    required this.position,
    required this.duration,
    required this.onSeek,
  });
  final Duration position, duration;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final totalMs = duration.inMilliseconds;
    final progress = totalMs <= 0
        ? 0.0
        : (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final active = Theme.of(context).colorScheme.primary;
    final inactive = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.22);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: totalMs <= 0
          ? null
          : (details) {
              final box = context.findRenderObject()! as RenderBox;
              final ratio = (details.localPosition.dx / box.size.width).clamp(
                0.0,
                1.0,
              );
              onSeek(Duration(milliseconds: (totalMs * ratio).round()));
            },
      child: SizedBox(
        height: 30,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: List.generate(28, (index) {
            final height = 6 + ((math.sin(index * 2.17).abs()) * 20).round();
            return Container(
              width: 3,
              height: height.toDouble(),
              decoration: BoxDecoration(
                color: index / 28 <= progress ? active : inactive,
                borderRadius: BorderRadius.circular(3),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class OurlyVideoPage extends StatefulWidget {
  const OurlyVideoPage({super.key, required this.url});
  final String url;
  @override
  State<OurlyVideoPage> createState() => _OurlyVideoPageState();
}

class _OurlyVideoPageState extends State<OurlyVideoPage>
    with WidgetsBindingObserver {
  late final VideoPlayerController _controller;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller
        .initialize()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((Object _) {
          if (mounted) setState(() => _error = 'Unable to load this video.');
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _controller.pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Video')),
    body: _error != null
        ? Center(child: Text(_error!))
        : !_controller.value.isInitialized
        ? const Center(child: CircularProgressIndicator())
        : Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: _controller.value.aspectRatio,
                    child: VideoPlayer(_controller),
                  ),
                ),
                VideoProgressIndicator(
                  _controller,
                  allowScrubbing: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                ),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: _controller,
                  builder: (_, value, _) => Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: value.isPlaying ? 'Pause video' : 'Play video',
                        onPressed: () => value.isPlaying
                            ? _controller.pause()
                            : _controller.play(),
                        icon: Icon(
                          value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                      Text(
                        '${value.position.inSeconds}s / ${value.duration.inSeconds}s',
                      ),
                      IconButton(
                        tooltip: value.volume == 0 ? 'Unmute' : 'Mute',
                        onPressed: () =>
                            _controller.setVolume(value.volume == 0 ? 1 : 0),
                        icon: Icon(
                          value.volume == 0
                              ? Icons.volume_off
                              : Icons.volume_up,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
  );
}
