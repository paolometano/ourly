part of '../ourly_firebase_app.dart';

/// A single conversation is the couple itself; no extra conversation documents.
class _ChatInbox extends StatefulWidget {
  const _ChatInbox({
    required this.uid,
    required this.coupleId,
    required this.openConversation,
    required this.onBack,
  });
  final String uid, coupleId;
  final int openConversation;
  final VoidCallback onBack;
  @override
  State<_ChatInbox> createState() => _ChatInboxState();
}

class _ChatInboxState extends State<_ChatInbox> {
  late int _handledOpenConversation = widget.openConversation;
  late final _latest = _col(widget.coupleId, 'messages')
      .orderBy('createdAt', descending: true)
      .limit(1)
      .snapshots(includeMetadataChanges: true);
  late final _read = _col(widget.coupleId, 'reads').doc(widget.uid).snapshots();
  late final _hiddenMessages = _col(
    widget.coupleId,
    'hiddenMessages',
  ).doc(widget.uid).collection('messages');
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _recipientReadSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _hiddenMessagesSubscription;
  final _hiddenMessageIds = <String>{};
  bool _hiddenMessagesReady = false;
  Object? _hiddenMessagesError;
  String? _recipientUid, _recipientReadUid, _recipientReadMessageId;
  Timestamp? _recipientReadAt;
  String? _failedMessagePreview;
  DateTime? _failedMessageAt;

  @override
  void initState() {
    super.initState();
    _hiddenMessagesSubscription = _hiddenMessages
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            if (!mounted) return;
            setState(() {
              _hiddenMessageIds
                ..clear()
                ..addAll(snapshot.docs.map((doc) => doc.id));
              _hiddenMessagesReady =
                  _hiddenMessagesReady || !snapshot.metadata.isFromCache;
              _hiddenMessagesError = null;
            });
          },
          onError: (Object error) {
            debugPrint('Ourly inbox hidden message updates failed: $error');
            if (mounted) setState(() => _hiddenMessagesError = error);
          },
        );
    unawaited(_watchRecipientRead());
  }

  Future<void> _watchRecipientRead() async {
    try {
      final couple = await FirebaseFirestore.instance
          .collection('couples')
          .doc(widget.coupleId)
          .get();
      if (!mounted) return;
      final members = (couple.data()?['memberIds'] as List?)
              ?.whereType<String>() ??
          const <String>[];
      final recipientUid = OurlyChat.partnerUid(members, widget.uid);
      if (recipientUid == null) return;
      _recipientUid = recipientUid;
      _recipientReadSubscription = _col(
        widget.coupleId,
        'reads',
      ).doc(recipientUid).snapshots().listen(
        (snapshot) {
          if (!mounted) return;
          final data = snapshot.data();
          setState(() {
            _recipientReadUid = snapshot.exists ? snapshot.id : null;
            final messageId = data?['messageId'];
            final readAt = data?['readAt'];
            _recipientReadMessageId = messageId is String ? messageId : null;
            _recipientReadAt = readAt is Timestamp ? readAt : null;
          });
        },
        onError: (Object error) {
          debugPrint('Ourly inbox recipient read updates failed: $error');
          if (mounted) {
            setState(() {
              _recipientReadUid = null;
              _recipientReadMessageId = null;
              _recipientReadAt = null;
            });
          }
        },
      );
    } catch (error) {
      debugPrint('Ourly inbox recipient read setup failed: $error');
    }
  }

  @override
  void dispose() {
    unawaited(_recipientReadSubscription?.cancel());
    unawaited(_hiddenMessagesSubscription?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ChatInbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_handledOpenConversation != widget.openConversation) {
      _handledOpenConversation = widget.openConversation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent != false) {
          _openConversation();
        }
      });
    }
  }

  Future<void> _openConversation() => pushOurlyConversation<void>(
    context,
    (_) => Scaffold(
      backgroundColor: cream,
      body: _ChatPage(
        uid: widget.uid,
        coupleId: widget.coupleId,
        active: true,
        onDeliveryFailure: (preview) {
          if (mounted) {
            setState(() {
              _failedMessagePreview = preview;
              _failedMessageAt = preview == null ? null : DateTime.now();
            });
          }
        },
        onBack: () => Navigator.of(context).maybePop(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => _inbox(context);

  Widget _inbox(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              Text(
                'Messages',
                style: TextStyle(
                  fontSize: 26,
                  color: ink,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _latest,
              builder: (context, latest) {
                if (latest.hasError)
                  return const Center(
                    child: Text(
                      'Unable to load your conversation. Check your connection.',
                    ),
                  );
                if (!latest.hasData)
                  return const Center(child: CircularProgressIndicator());
                final latestMessage = latest.data!.docs.firstOrNull;
                final data = latestMessage?.data();
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: _read,
                  builder: (context, read) {
                    if (read.hasError)
                      return const Center(
                        child: Text(
                          'Unable to load read status. Please reopen Messages.',
                        ),
                      );
                    final unread = OurlyChat.unread(
                      data,
                      widget.uid,
                      read.data?.data()?['readAt'] is Timestamp
                          ? read.data!.data()!['readAt'] as Timestamp
                          : null,
                    );
                    final messageAt = data?['createdAt'];
                    final failedIsLatest =
                        _failedMessagePreview != null &&
                        (messageAt is! Timestamp ||
                            (_failedMessageAt != null &&
                                _failedMessageAt!.isAfter(messageAt.toDate())));
                    final latestIsHidden =
                        latestMessage != null &&
                        _hiddenMessageIds.contains(latestMessage.id);
                    final status = failedIsLatest
                        ? 'Failed'
                        : OurlyChat.deliveryStatus(
                            senderUid: data?['senderId'] as String? ?? '',
                            currentUid: widget.uid,
                            recipientUid: _recipientUid ?? '',
                            receiptUid: _recipientReadUid,
                            pending:
                                latestMessage?.metadata.hasPendingWrites ??
                                false,
                            failed: false,
                            messageId: latestMessage?.id ?? '',
                            messageAt: data?['createdAt'] as Timestamp?,
                            readMessageId: _recipientReadMessageId,
                            readAt: _recipientReadAt,
                          );
                    final preview = failedIsLatest
                        ? _failedMessagePreview
                        : latestMessage == null
                        ? null
                        : !_hiddenMessagesReady
                        ? _hiddenMessagesError == null
                              ? 'Loading conversation…'
                              : 'Unable to verify hidden messages.'
                        : data == null
                        ? null
                        : OurlyChat.preview(data, hidden: latestIsHidden);
                    final sender =
                        failedIsLatest || data?['senderId'] == widget.uid
                        ? 'You: '
                        : '';
                    return _PartnerBuilder(
                      uid: widget.uid,
                      coupleId: widget.coupleId,
                      builder: (context, name) => ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Material(
                            color: cardSurface,
                            borderRadius: BorderRadius.circular(22),
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(14),
                              leading: OurlyPartnerAvatar(
                                uid: widget.uid,
                                coupleId: widget.coupleId,
                                radius: 26,
                              ),
                              title: Text(
                                name,
                                style: TextStyle(
                                  color: ink,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              subtitle: Text(
                                preview == null
                                    ? 'Start your private conversation ♡'
                                    : '$sender$preview${status == null ? '' : ' · $status'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (data?['createdAt'] is Timestamp)
                                    Text(
                                      _shortDate(
                                        (data!['createdAt'] as Timestamp)
                                            .toDate(),
                                      ),
                                    ),
                                  if (data?['createdAt'] is Timestamp)
                                    Text(_hm(data!['createdAt'] as Timestamp)),
                                  if (unread)
                                    Semantics(
                                      label: 'Unread messages',
                                      child: Icon(
                                        Icons.circle,
                                        size: 10,
                                        color: pink,
                                      ),
                                    ),
                                ],
                              ),
                              onTap: _openConversation,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
