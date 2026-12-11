import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../services/ourly_watch_together.dart';

class OurlyWatchTogetherPage extends StatefulWidget {
  const OurlyWatchTogetherPage({
    super.key,
    required this.uid,
    required this.coupleId,
  });

  final String uid;
  final String coupleId;

  @override
  State<OurlyWatchTogetherPage> createState() => _OurlyWatchTogetherPageState();
}

class _OurlyWatchTogetherPageState extends State<OurlyWatchTogetherPage>
    with WidgetsBindingObserver {
  late final OurlyWatchRepository _room = OurlyWatchRepository(
    uid: widget.uid,
    coupleId: widget.coupleId,
  );
  late final YoutubePlayerController _player = YoutubePlayerController(
    params: const YoutubePlayerParams(
      showControls: true,
      showFullscreenButton: true,
      playsInline: true,
      privacyEnhancedMode: true,
      enableCaption: true,
    ),
  );
  final _message = TextEditingController();
  StreamSubscription<OurlyWatchSession?>? _sessionSubscription;
  StreamSubscription<YoutubePlayerValue>? _playerSubscription;
  Timer? _heartbeat;
  Timer? _presenceHeartbeat;
  Timer? _reactionExpiryTimer;
  OurlyWatchSession? _session;
  final List<_WatchReactionEffect> _localReactions = [];
  late final OurlyWatchReactionQueue _reactionQueue = OurlyWatchReactionQueue(
    send: (reactionId, emoji) =>
        _room.sendReaction(emoji, reactionId: reactionId),
    onError: _onReactionFailure,
  );
  int _appliedRevision = -1;
  DateTime _suppressLocalUntil = DateTime.fromMillisecondsSinceEpoch(0);
  PlayerState _lastPlayerState = PlayerState.unknown;
  bool _writing = false;
  bool _sendingMessage = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionSubscription = _room.watchSession().listen(
      _applyRemote,
      onError: (Object error) =>
          _setError('Unable to connect to the room: $error'),
    );
    _playerSubscription = _player.stream.listen(_onPlayerValue);
    unawaited(_room.setPresence(true));
    _presenceHeartbeat = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(_room.setPresence(true)),
    );
    _heartbeat = Timer.periodic(
      const Duration(seconds: 8),
      (_) => unawaited(_publishHeartbeat()),
    );
    _reactionExpiryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final cutoff = DateTime.now().subtract(const Duration(seconds: 6));
      final previousLength = _localReactions.length;
      _localReactions.removeWhere(
        (effect) => !effect.createdAt.isAfter(cutoff),
      );
      if (mounted && previousLength != _localReactions.length) setState(() {});
    });
  }

  void _setError(String value) {
    if (mounted) setState(() => _error = value);
  }

  Future<void> _applyRemote(OurlyWatchSession? remote) async {
    if (remote == null ||
        !OurlyWatchSyncPolicy.shouldApplyRemote(
          appliedRevision: _appliedRevision,
          remote: remote,
        )) {
      if (mounted && remote == null) setState(() => _session = null);
      return;
    }
    _appliedRevision = remote.revision;
    _session = remote;
    if (mounted) setState(() => _error = null);
    _suppressLocalUntil = DateTime.now().add(const Duration(seconds: 2));
    try {
      final data = await _player.videoData;
      final target = remote.projectedPosition(DateTime.now());
      if (data.videoId != remote.videoId) {
        if (remote.playing) {
          await _player.loadVideoById(
            videoId: remote.videoId,
            startSeconds: target.inMilliseconds / 1000,
          );
        } else {
          await _player.cueVideoById(
            videoId: remote.videoId,
            startSeconds: target.inMilliseconds / 1000,
          );
        }
      } else {
        final local = Duration(
          milliseconds: ((await _player.currentTime) * 1000).round(),
        );
        if (OurlyWatchSyncPolicy.shouldCorrectDrift(local, target)) {
          await _player.seekTo(seconds: target.inMilliseconds / 1000);
        }
        if (remote.playing) {
          await _player.playVideo();
        } else {
          await _player.pauseVideo();
        }
      }
    } catch (error) {
      _setError(
        'This video may be unavailable, private, restricted, or blocked from embedding.',
      );
    }
  }

  void _onPlayerValue(YoutubePlayerValue value) {
    final state = value.playerState;
    if (state == _lastPlayerState) return;
    _lastPlayerState = state;
    if (DateTime.now().isBefore(_suppressLocalUntil)) return;
    if (state == PlayerState.playing || state == PlayerState.paused) {
      unawaited(_publishPlayerState(state == PlayerState.playing));
    }
    if (value.error != YoutubeError.none) {
      _setError(
        'YouTube could not play this video. It may be private, restricted, unavailable, or embedding-disabled.',
      );
    }
  }

  Future<void> _publishPlayerState(bool playing) async {
    final session = _session;
    if (_writing || session == null || session.videoId.isEmpty) return;
    _writing = true;
    try {
      final seconds = await _player.currentTime;
      await _room.setPlayback(
        videoId: session.videoId,
        playing: playing,
        position: Duration(milliseconds: (seconds * 1000).round()),
      );
    } catch (error) {
      _setError('Unable to synchronize playback: $error');
    } finally {
      _writing = false;
    }
  }

  Future<void> _publishHeartbeat() async {
    if (_lastPlayerState != PlayerState.playing ||
        DateTime.now().isBefore(_suppressLocalUntil))
      return;
    await _publishPlayerState(true);
  }

  Future<void> _selectVideo(String videoId) async {
    try {
      await _room.setPlayback(
        videoId: videoId,
        playing: false,
        position: Duration.zero,
      );
    } catch (error) {
      _setError('Unable to select video: $error');
    }
  }

  Future<void> _addVideo() async {
    final link = TextEditingController();
    final title = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add a YouTube video'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: link,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'YouTube link or video ID',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: title,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Title (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await _room.addVideo(link.text, title: title.text);
    } catch (error) {
      _setError('$error');
    } finally {
      link.dispose();
      title.dispose();
    }
  }

  Future<void> _sendMessage() async {
    final text = _message.text;
    if (text.trim().isEmpty || _sendingMessage) return;
    _sendingMessage = true;
    try {
      await _room.sendMessage(text);
      if (_message.text == text) _message.clear();
    } catch (error) {
      _setError('Unable to send room message: $error');
    } finally {
      _sendingMessage = false;
    }
  }

  void _sendReaction(String emoji) {
    final effect = _WatchReactionEffect(
      id: _room.newReactionId(),
      emoji: emoji,
      createdAt: DateTime.now(),
    );
    setState(() {
      _localReactions.add(effect);
      if (_localReactions.length > 8) _localReactions.removeAt(0);
    });
    _reactionQueue.enqueue(reactionId: effect.id, emoji: emoji);
  }

  void _onReactionFailure(Object error, StackTrace stackTrace) {
    final code = error is FirebaseException
        ? '${error.plugin}/${error.code}'
        : error.runtimeType.toString();
    debugPrint('Ourly Watch Together reaction write failed ($code).');
    _setError(
      'Reaction could not be sent. Check your connection and try again.',
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final connected = state == AppLifecycleState.resumed;
    unawaited(_room.setPresence(connected));
    if (!connected) unawaited(_player.pauseVideo());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeat?.cancel();
    _presenceHeartbeat?.cancel();
    _reactionExpiryTimer?.cancel();
    _reactionQueue.dispose();
    unawaited(_room.setPresence(false));
    unawaited(_sessionSubscription?.cancel());
    unawaited(_playerSubscription?.cancel());
    unawaited(_player.close());
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Watch Together'),
        actions: [
          IconButton(
            tooltip: 'Add YouTube video',
            onPressed: _addVideo,
            icon: const Icon(Icons.playlist_add_rounded),
          ),
        ],
      ),
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final landscape =
                MediaQuery.orientationOf(context) == Orientation.landscape;
            final playerHeight = (constraints.maxWidth * 9 / 16).clamp(
              120.0,
              constraints.maxHeight * (landscape ? .38 : .34),
            );
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                children: [
                  _Presence(room: _room, uid: widget.uid),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: playerHeight,
                    width: double.infinity,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: ColoredBox(
                        color: Colors.black,
                        child: _session?.videoId.isNotEmpty == true
                            ? YoutubePlayer(
                                controller: _player,
                                aspectRatio: 16 / 9,
                              )
                            : const Center(
                                child: Text(
                                  'Add or choose a video to begin',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                      ),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        _error!,
                        style: TextStyle(color: colors.error),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (!landscape)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Watchlist'),
                      children: [
                        _Watchlist(room: _room, onSelect: _selectVideo),
                      ],
                    ),
                  _Reactions(room: _room, localReactions: _localReactions),
                  const SizedBox(height: 4),
                  Expanded(
                    child: _RoomChat(room: _room, uid: widget.uid),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _message,
                          maxLength: 300,
                          minLines: 1,
                          maxLines: 3,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendMessage(),
                          decoration: const InputDecoration(
                            hintText: 'Message the room',
                            counterText: '',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Send room message',
                        onPressed: _sendingMessage ? null : _sendMessage,
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: ['❤️', '😂', '😍', '😮', '👏'].map((emoji) {
                      return IconButton(
                        tooltip: 'React $emoji',
                        onPressed: () => _sendReaction(emoji),
                        icon: Text(emoji, style: const TextStyle(fontSize: 24)),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Presence extends StatelessWidget {
  const _Presence({required this.room, required this.uid});
  final OurlyWatchRepository room;
  final String uid;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<String>>(
    stream: room.members(),
    builder: (context, members) =>
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: room.presence(),
          builder: (context, snapshot) {
            if (snapshot.hasError || members.hasError) {
              return const Text('Connection status unavailable');
            }
            final now = DateTime.now();
            final connected =
                snapshot.data?.docs
                    .where((doc) {
                      final data = doc.data();
                      final updated = (data['updatedAt'] as Timestamp?)
                          ?.toDate();
                      return data['connected'] == true &&
                          updated != null &&
                          now.difference(updated) < const Duration(seconds: 50);
                    })
                    .map((doc) => doc.id)
                    .toSet() ??
                <String>{};
            final memberIds = members.data ?? const <String>[];
            return Wrap(
              spacing: 8,
              runSpacing: 6,
              children: memberIds.map((member) {
                final online = connected.contains(member);
                return Chip(
                  avatar: Icon(
                    Icons.circle,
                    size: 11,
                    color: online ? Colors.green : Colors.grey,
                  ),
                  label: Text(
                    '${member == uid ? 'You' : 'Partner'} · ${online ? 'Connected' : 'Away'}',
                  ),
                );
              }).toList(),
            );
          },
        ),
  );
}

class _Watchlist extends StatelessWidget {
  const _Watchlist({required this.room, required this.onSelect});
  final OurlyWatchRepository room;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Watchlist', style: Theme.of(context).textTheme.titleLarge),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: room.watchList(),
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return const Text('Unable to load the watchlist.');
          if (!snapshot.hasData) return const LinearProgressIndicator();
          if (snapshot.data!.docs.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('No saved videos yet.'),
            );
          }
          return Column(
            children: snapshot.data!.docs.map((doc) {
              final data = doc.data();
              final id = data['videoId'] as String;
              final title = (data['title'] as String?)?.trim();
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.ondemand_video_rounded),
                title: Text(title?.isNotEmpty == true ? title! : id),
                subtitle: title?.isNotEmpty == true ? Text(id) : null,
                onTap: () => onSelect(id),
                trailing: IconButton(
                  tooltip: 'Remove from watchlist',
                  onPressed: () => room.removeVideo(id),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              );
            }).toList(),
          );
        },
      ),
    ],
  );
}

class _RoomChat extends StatefulWidget {
  const _RoomChat({required this.room, required this.uid});
  final OurlyWatchRepository room;
  final String uid;

  @override
  State<_RoomChat> createState() => _RoomChatState();
}

class _RoomChatState extends State<_RoomChat> {
  final _scroll = ScrollController();
  bool _showLatest = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final next = _scroll.hasClients && _scroll.offset > 100;
    if (next != _showLatest) setState(() => _showLatest = next);
  }

  Future<void> _jumpToLatest() => _scroll.animateTo(
    0,
    duration: const Duration(milliseconds: 280),
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Room chat', style: Theme.of(context).textTheme.titleLarge),
      const Text(
        'Room messages are private to the couple, but are not end-to-end encrypted.',
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.room.messages(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(child: Text('Unable to load room chat.'));
            }
            final docs = snapshot.data?.docs.take(50).toList() ?? const [];
            return Stack(
              children: [
                ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(top: 6, bottom: 52),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final mine = doc.data()['senderId'] == widget.uid;
                    return Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: mine
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(doc.data()['text'] as String? ?? ''),
                      ),
                    );
                  },
                ),
                if (_showLatest)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: FloatingActionButton.small(
                      heroTag: 'watch-chat-latest',
                      tooltip: 'Jump to latest message',
                      onPressed: _jumpToLatest,
                      child: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );
}

class _WatchReactionEffect {
  const _WatchReactionEffect({
    required this.id,
    required this.emoji,
    required this.createdAt,
  });

  final String id;
  final String emoji;
  final DateTime createdAt;
}

class _Reactions extends StatefulWidget {
  const _Reactions({required this.room, required this.localReactions});

  final OurlyWatchRepository room;
  final List<_WatchReactionEffect> localReactions;

  @override
  State<_Reactions> createState() => _ReactionsState();
}

class _ReactionsState extends State<_Reactions> {
  Timer? _refreshTimer;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _reactionStream =
      widget.room.reactions();

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _reactionStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Text('Reactions temporarily unavailable.');
          }
          final cutoff = DateTime.now().subtract(const Duration(seconds: 6));
          final recent = <String, String>{
            for (final effect in widget.localReactions)
              if (effect.createdAt.isAfter(cutoff)) effect.id: effect.emoji,
          };
          for (final doc in snapshot.data?.docs ?? const []) {
            final data = doc.data();
            final created = (data['createdAt'] as Timestamp?)?.toDate();
            if (!recent.containsKey(doc.id) &&
                created != null &&
                created.isAfter(cutoff)) {
              recent[doc.id] = data['emoji'] as String? ?? '';
            }
            if (recent.length == 8) break;
          }
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: recent.isEmpty
                ? const SizedBox.shrink()
                : Wrap(
                    key: ValueKey(recent.keys.join()),
                    alignment: WrapAlignment.center,
                    children: recent.entries
                        .map(
                          (effect) => Padding(
                            padding: const EdgeInsets.all(4),
                            child: Text(
                              effect.value,
                              style: const TextStyle(fontSize: 30),
                            ),
                          ),
                        )
                        .toList(),
                  ),
          );
        },
      );
}
