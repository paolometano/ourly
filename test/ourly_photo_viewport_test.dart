import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_photo_viewport.dart';

void main() {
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
}
