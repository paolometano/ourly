import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_memory_photo_viewer.dart';
import 'package:our_app/widgets/ourly_photo_viewport.dart';

final _pixel = MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
  ),
);

void main() {
  testWidgets('photo viewer fills the screen and exposes an accessible close', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => OurlyMemoryPhotoViewer(
                    image: _pixel,
                    title: 'A memory',
                    caption: 'Together',
                    onEdit: () {},
                  ),
                ),
              ),
              child: const Text('Open photo'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open photo'));
    await tester.pumpAndSettle();

    expect(find.byType(OurlyPhotoViewport), findsOneWidget);
    expect(
      tester.getSize(find.byType(InteractiveViewer)),
      const Size(800, 600),
    );
    expect(find.byTooltip('Close photo'), findsOneWidget);
    expect(find.byTooltip('Edit memory'), findsOneWidget);
    expect(find.text('A memory'), findsOneWidget);
    expect(find.text('Together'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close and edit actions return through the navigation route', (
    tester,
  ) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => OurlyMemoryPhotoViewer(
                    image: _pixel,
                    title: '',
                    caption: '',
                    onEdit: () => edits++,
                  ),
                ),
              ),
              child: const Text('Open photo'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close photo'));
    await tester.pumpAndSettle();
    expect(find.text('Open photo'), findsOneWidget);
    expect(edits, 0);

    await tester.tap(find.text('Open photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit memory'));
    await tester.pumpAndSettle();
    expect(find.text('Open photo'), findsOneWidget);
    expect(edits, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back closes the full-screen photo viewer', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => OurlyMemoryPhotoViewer(
                    image: _pixel,
                    title: '',
                    caption: '',
                    onEdit: () {},
                  ),
                ),
              ),
              child: const Text('Open photo'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open photo'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Open photo'), findsOneWidget);
    expect(find.byType(OurlyMemoryPhotoViewer), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
