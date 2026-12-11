import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_photo_viewport.dart';

void main() {
  Future<void> doubleTapAt(WidgetTester tester, Offset position) async {
    await tester.tapAt(position);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(position);
    await tester.pumpAndSettle();
  }

  testWidgets('small photos use the full centered zoom viewport', (
    tester,
  ) async {
    final image = MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OurlyPhotoViewport(image: image)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(InteractiveViewer)),
      const Size(800, 600),
    );
    expect(tester.getSize(find.byType(Image)), const Size(800, 600));
    expect(tester.getCenter(find.byType(Image)), const Offset(400, 300));
    final photo = tester.widget<Image>(find.byType(Image));
    expect(photo.fit, BoxFit.contain);
    expect(photo.alignment, Alignment.center);
    expect(tester.takeException(), isNull);
  });

  testWidgets('double tap zooms around the tapped point and toggles back', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyPhotoViewport(
            image: MemoryImage(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
              ),
            ),
            onTap: () => taps++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    await doubleTapAt(tester, const Offset(400, 300));
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2.5);
    expect(taps, 0);

    await doubleTapAt(tester, const Offset(400, 300));
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1);
    expect(taps, 0);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 350));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pinch zoom remains enabled', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyPhotoViewport(
            image: MemoryImage(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    final first = await tester.startGesture(const Offset(350, 300), pointer: 1);
    final second = await tester.startGesture(
      const Offset(450, 300),
      pointer: 2,
    );
    await first.moveTo(const Offset(320, 300));
    await second.moveTo(const Offset(480, 300));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
    final initialTranslationX = controller.value.entry(0, 3);
    final pan = await tester.startGesture(const Offset(400, 300));
    await pan.moveBy(const Offset(-30, 0));
    await tester.pump();
    expect(controller.value.entry(0, 3), isNot(initialTranslationX));
    await pan.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid image data shows a graceful error placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyPhotoViewport(
            image: MemoryImage(Uint8List.fromList([0, 1, 2, 3])),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
