import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_chat.dart';

void main() {
  test(
    'reactions are keyed by stable user IDs and can be changed or removed',
    () {
      final initial = OurlyChat.updateReaction(null, 'alice', '❤️');
      expect(initial, {'alice': '❤️'});
      expect(OurlyChat.updateReaction(initial, 'alice', '😂'), {'alice': '😂'});
      expect(OurlyChat.updateReaction(initial, 'alice', '❤️'), isEmpty);
      expect(OurlyChat.updateReaction(initial, 'bob', '👍'), {
        'alice': '❤️',
        'bob': '👍',
      });
      expect(
        OurlyChat.updateReaction(initial, 'alice', 'not-an-emoji'),
        initial,
      );
      expect(
        OurlyChat.reactionCounts({
          'alice': '❤️',
          'bob': '❤️',
          'carol': '😂',
          'invalid': 'bad',
        }),
        {'❤️': 2, '😂': 1},
      );
    },
  );

  test('pinned messages have a bounded capacity', () {
    expect(OurlyChat.maxPinnedMessages, 50);
    expect(OurlyChat.canPin(49), isTrue);
    expect(OurlyChat.canPin(50), isFalse);
  });

  test('search is case-insensitive, literal, and ignores empty queries', () {
    expect(
      OurlyChat.matchesSearch({'text': 'Hello, partner!'}, 'PARTNER'),
      isTrue,
    );
    expect(
      OurlyChat.matchesSearch({'text': 'Hello, partner!'}, 'a+b'),
      isFalse,
    );
    expect(OurlyChat.matchesSearch({'text': 'Hello'}, '  '), isFalse);
    expect(OurlyChat.matchesSearch({'type': 'image'}, 'photo'), isFalse);
    expect(OurlyChat.searchScanLimit, 500);
    expect(OurlyChat.searchHighlightSegments('hi partner!', 'PARTNER'), [
      ('hi ', false),
      ('partner', true),
      ('!', false),
    ]);
  });

  test('media gallery categorizes supported attachment types only', () {
    expect(OurlyChat.mediaCategory({'type': 'image'}), 'Photos');
    expect(OurlyChat.mediaCategory({'type': 'video'}), 'Videos');
    expect(OurlyChat.mediaCategory({'type': 'audio'}), 'Voice Messages');
    expect(OurlyChat.mediaCategory({'type': 'text'}), isNull);
    expect(OurlyChat.mediaCategory({}), isNull);
    expect(OurlyChat.mediaScanLimit, 150);
    expect(
      OurlyChat.mediaThumbnailUrl(
        'https://res.cloudinary.com/demo/image/upload/pic.jpg',
        'image',
      ),
      'https://res.cloudinary.com/demo/image/upload/w_240,h_160,c_fill/pic.jpg',
    );
    expect(
      OurlyChat.mediaThumbnailUrl(
        'https://res.cloudinary.com/demo/video/upload/clip.mp4',
        'video',
      ),
      'https://res.cloudinary.com/demo/video/upload/so_0,w_240,h_160,c_fill,f_jpg/clip.jpg',
    );
    expect(
      OurlyChat.mediaThumbnailUrl('https://example.com/media', 'audio'),
      isNull,
    );
  });

  test('delivery status uses the recipient read position for each message', () {
    final sentAt = Timestamp(100, 0);
    String? status({
      String senderUid = 'alice',
      String currentUid = 'alice',
      String recipientUid = 'bob',
      String? receiptUid = 'bob',
      bool pending = false,
      bool failed = false,
      String messageId = 'message-2',
      Timestamp? messageAt,
      String? readMessageId,
      Timestamp? readAt,
    }) => OurlyChat.deliveryStatus(
      senderUid: senderUid,
      currentUid: currentUid,
      recipientUid: recipientUid,
      receiptUid: receiptUid,
      pending: pending,
      failed: failed,
      messageId: messageId,
      messageAt: messageAt ?? sentAt,
      readMessageId: readMessageId,
      readAt: readAt,
    );

    expect(status(receiptUid: null), 'Sent', reason: 'recipient offline');
    expect(status(receiptUid: null), 'Sent', reason: 'chat not opened');
    expect(
      status(receiptUid: 'alice', readMessageId: 'message-2', readAt: sentAt),
      'Sent',
      reason: 'sender reading their own message is not recipient confirmation',
    );
    expect(
      status(readMessageId: 'message-2', readAt: sentAt),
      'Seen',
      reason: 'recipient cursor reached this message',
    );
    expect(
      status(readMessageId: 'older-message', readAt: Timestamp(99, 0)),
      'Sent',
      reason: 'previous reads do not mark a new message seen',
    );
    expect(
      status(messageAt: null, pending: true),
      'Sending',
      reason: 'pending server timestamp',
    );
    expect(status(pending: true), 'Sending');
    expect(status(failed: true), 'Failed');
    expect(status(), 'Sent');
    expect(status(messageAt: null), 'Sent');
    expect(status(readAt: Timestamp(101, 0)), 'Sent');
    expect(
      status(
        messageId: 'message-b',
        readMessageId: 'message-a',
        readAt: sentAt,
      ),
      'Sent',
      reason: 'same-time cursor before this message',
    );
    expect(
      status(
        messageId: 'message-a',
        readMessageId: 'message-b',
        readAt: sentAt,
      ),
      'Seen',
      reason: 'same-time cursor after this message',
    );
    expect(
      status(
        senderUid: 'bob',
        currentUid: 'alice',
        readMessageId: 'message-2',
        readAt: sentAt,
      ),
      isNull,
      reason: 'incoming messages have no outgoing status',
    );
    expect(
      status(
        recipientUid: 'alice',
        receiptUid: 'alice',
        readMessageId: 'message-2',
        readAt: sentAt,
      ),
      'Sent',
      reason: 'current user cannot be their own recipient',
    );
    expect(OurlyChat.partnerUid(['alice', 'bob'], 'alice'), 'bob');
    expect(OurlyChat.partnerUid(['alice', 'bob'], 'eve'), isNull);

    final inboxStatus = status(readMessageId: 'message-2', readAt: sentAt);
    final conversationStatus = status(
      readMessageId: 'message-2',
      readAt: sentAt,
    );
    expect(inboxStatus, conversationStatus);
    expect({
      status(receiptUid: null),
      status(pending: true),
      status(failed: true),
      status(readMessageId: 'message-2', readAt: sentAt),
    }, isNot(contains('Delivered')));
  });

  test(
    'read positions advance monotonically for rapid and out-of-order reads',
    () {
      final sameTime = Timestamp(100, 0);
      expect(
        OurlyChat.readPositionIsAtOrAfter(
          readAt: sameTime,
          readMessageId: 'message-3',
          messageAt: sameTime,
          messageId: 'message-2',
        ),
        isTrue,
      );
      expect(
        OurlyChat.readPositionIsAtOrAfter(
          readAt: sameTime,
          readMessageId: 'message-1',
          messageAt: sameTime,
          messageId: 'message-2',
        ),
        isFalse,
      );
      expect(
        OurlyChat.readPositionIsAtOrAfter(
          readAt: Timestamp(101, 0),
          readMessageId: 'later-message',
          messageAt: sameTime,
          messageId: 'message-2',
        ),
        isTrue,
      );
      expect(
        OurlyChat.readPositionIsAtOrAfter(
          readAt: Timestamp(99, 0),
          readMessageId: 'older-message',
          messageAt: sameTime,
          messageId: 'message-2',
        ),
        isFalse,
      );
      expect(
        OurlyChat.readPositionIsAtOrAfter(
          readAt: sameTime,
          readMessageId: null,
          messageAt: sameTime,
          messageId: 'message-2',
        ),
        isFalse,
      );
    },
  );

  test('legacy and media messages have bounded previews', () {
    expect(OurlyChat.preview({'text': 'Hello'}), 'Hello');
    expect(OurlyChat.preview({'type': 'image'}), 'Photo');
    expect(OurlyChat.preview({'type': 'audio'}), 'Voice message');
    expect(
      OurlyChat.preview({'text': 'Deleted text', 'deletedForEveryone': true}),
      'This message was deleted',
    );
    expect(
      OurlyChat.preview({'text': 'Hidden text'}, hidden: true),
      'Message unavailable',
    );
    expect(OurlyChat.preview({}), 'Message unavailable');
    expect(OurlyChat.preview({'text': '❤️' * 200}).runes.length, 160);
  });

  test(
    'chat links preserve full HTTPS URLs and ignore trailing punctuation',
    () {
      final links = OurlyChat.linksIn(
        'Watch https://youtu.be/dQw4w9WgXcQ?t=12&feature=share, then visit https://example.com/path?q=a+b.',
      );
      expect(links.map((link) => link.url), [
        'https://youtu.be/dQw4w9WgXcQ?t=12&feature=share',
        'https://example.com/path?q=a+b',
      ]);
    },
  );
  test('unread cursor never counts own or pending messages', () {
    final time = Timestamp(100, 0);
    final message = {'senderId': 'partner', 'createdAt': time};
    expect(OurlyChat.unread(message, 'me', null), isTrue);
    expect(OurlyChat.unread(message, 'me', Timestamp(99, 0)), isTrue);
    expect(OurlyChat.unread(message, 'me', time), isFalse);
    expect(OurlyChat.unread(message, 'partner', null), isFalse);
    expect(OurlyChat.unread({'senderId': 'partner'}, 'me', null), isFalse);
  });
  test('reply stores a compact snapshot without copying media URLs', () {
    final reply = OurlyChat.reply('one', {
      'senderId': 'partner',
      'type': 'audio',
      'mediaUrl': 'https://example.test/voice',
    }, 'Love');
    expect(reply['messageId'], 'one');
    expect(reply['preview'], 'Voice message');
    expect(reply.containsKey('mediaUrl'), isFalse);
  });
}
