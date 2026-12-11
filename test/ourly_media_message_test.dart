import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_media_message.dart';

void main() {
  testWidgets('stickers use contained transparent-style image layout', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OurlyMediaMessage(
            url: 'https://example.com/sticker.webp',
            type: 'image',
            isSticker: true,
          ),
        ),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.width, 170);
    expect(image.height, 170);
    expect(image.fit, BoxFit.contain);
  });

  testWidgets('voice messages expose the supported playback speeds', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OurlyMediaMessage(
            url: 'https://example.com/voice.m4a',
            type: 'audio',
          ),
        ),
      ),
    );

    expect(find.text('1.0x'), findsOneWidget);
    await tester.tap(find.text('1.0x'));
    await tester.pump();
    expect(find.text('1.5x'), findsOneWidget);
    await tester.tap(find.text('1.5x'));
    await tester.pump();
    expect(find.text('2.0x'), findsOneWidget);
    await tester.tap(find.text('2.0x'));
    await tester.pump();
    expect(find.text('1.0x'), findsOneWidget);
  });
}
