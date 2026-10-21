import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'ourly_photo_viewport.dart';

class OurlyMediaMessage extends StatefulWidget {
  const OurlyMediaMessage({super.key, required this.url, required this.type});
  final String url, type;
  @override
  State<OurlyMediaMessage> createState() => _OurlyMediaMessageState();
}

class _OurlyMediaMessageState extends State<OurlyMediaMessage> {
  AudioPlayer? _audio;
  StreamSubscription<PlayerState>? _state;
  bool _playing = false, _busy = false;
  String? _error;
  @override
  void dispose() {
    _state?.cancel();
    _audio?.dispose();
    super.dispose();
  }

  Future<void> _toggleAudio() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_audio == null) {
        _audio = AudioPlayer();
        _state = _audio!.onPlayerStateChanged.listen((value) {
          if (mounted) setState(() => _playing = value == PlayerState.playing);
        });
      }
      if (_playing) {
        await _audio!.pause();
      } else {
        await _audio!.play(UrlSource(widget.url));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to play this voice note.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
              const Flexible(child: Text('Voice note')),
              const SizedBox(width: 8),
              const Icon(Icons.graphic_eq_rounded),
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
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          widget.url,
          width: 230,
          height: 180,
          fit: BoxFit.cover,
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : const SizedBox(
                  width: 180,
                  height: 120,
                  child: Center(child: CircularProgressIndicator()),
                ),
          errorBuilder: (_, _, _) => const Padding(
            padding: EdgeInsets.all(20),
            child: Icon(Icons.broken_image_outlined),
          ),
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
