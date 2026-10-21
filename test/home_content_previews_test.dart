import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/home_content_previews.dart';

Widget previewApp({
  required ValueChanged<int> onNavigate,
  Stream<List<HomePreviewItem>>? plans,
  Stream<List<HomePreviewItem>>? notes,
  Stream<List<HomePreviewItem>>? memories,
  double width = 390,
  double textScale = 1,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HomeContentPreviews(
              plans: plans ?? Stream.value(const []),
              notes: notes ?? Stream.value(const []),
              memories: memories ?? Stream.value(const []),
              onNavigate: onNavigate,
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'plans include all of today, sort upcoming dates, and omit past days',
    () {
      final now = DateTime(2026, 10, 20, 18);
      final items = [
        HomePreviewItem(title: 'Next month', date: DateTime(2026, 11, 1)),
        const HomePreviewItem(title: 'No date'),
        HomePreviewItem(
          title: 'Yesterday',
          date: DateTime(2026, 10, 19, 23, 59),
        ),
        HomePreviewItem(title: 'Tomorrow', date: DateTime(2026, 10, 21)),
        HomePreviewItem(title: 'Today', date: DateTime(2026, 10, 20)),
      ];
      expect(selectHomePlans(items, now).map((item) => item.title), [
        'Today',
        'Tomorrow',
        'Next month',
      ]);
      // Filtering and sorting the preview must not change the source list.
      expect(items.first.title, 'Next month');
      expect(selectHomePlans(items.sublist(1, 3), now).single.title, 'No date');
    },
  );

  testWidgets('preview cards and View all open each designated tab', (
    tester,
  ) async {
    final destinations = <int>[];
    await tester.pumpWidget(
      previewApp(
        onNavigate: destinations.add,
        plans: Stream.value(const [
          HomePreviewItem(title: 'Dinner together', time: '7:00 PM'),
        ]),
        notes: Stream.value(const [
          HomePreviewItem(
            title: 'Our goals',
            body: 'Build a happy future together',
          ),
        ]),
        memories: Stream.value(const [HomePreviewItem(title: 'Sunset date')]),
      ),
    );
    await tester.pumpAndSettle();

    for (final title in ['Dinner together', 'Our goals', 'Sunset date']) {
      await tapVisible(tester, find.text(title));
    }
    final links = find.widgetWithText(TextButton, 'View all');
    for (var i = 0; i < 3; i++) {
      await tapVisible(tester, links.at(i));
    }
    expect(destinations, [2, 3, 4, 2, 3, 4]);
    expect(find.text('Build a happy future together'), findsOneWidget);
    expect(find.textContaining('7:00 PM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all empty sections remain clickable', (tester) async {
    final destinations = <int>[];
    await tester.pumpWidget(previewApp(onNavigate: destinations.add));
    await tester.pumpAndSettle();
    for (final title in ['Plans', 'Notes', 'Memories']) {
      await tapVisible(tester, find.text('Open $title'));
    }
    expect(destinations, [2, 3, 4]);
  });

  testWidgets('notes update live without reopening Home', (tester) async {
    final notes = StreamController<List<HomePreviewItem>>();
    addTearDown(notes.close);
    await tester.pumpWidget(
      previewApp(onNavigate: (_) {}, notes: notes.stream),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    notes.add(const [HomePreviewItem(title: 'First note')]);
    await tester.pumpAndSettle();
    expect(find.text('First note'), findsOneWidget);
    notes.add(const [HomePreviewItem(title: 'Updated note')]);
    await tester.pumpAndSettle();
    expect(find.text('First note'), findsNothing);
    expect(find.text('Updated note'), findsOneWidget);
    notes.add(const []);
    await tester.pumpAndSettle();
    expect(find.text('Open Notes'), findsOneWidget);
  });

  testWidgets('a failed section keeps the other sections usable', (
    tester,
  ) async {
    final plans = StreamController<List<HomePreviewItem>>();
    addTearDown(plans.close);
    final destinations = <int>[];
    await tester.pumpWidget(
      previewApp(
        onNavigate: destinations.add,
        plans: plans.stream,
        notes: Stream.value(const [
          HomePreviewItem(title: 'A little love note'),
        ]),
      ),
    );
    plans.addError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to load plans'), findsOneWidget);
    await tapVisible(tester, find.text('Open Plans'));
    await tapVisible(tester, find.text('A little love note'));
    expect(destinations, [2, 3]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow screens and large text fit, including missing photos', (
    tester,
  ) async {
    await tester.pumpWidget(
      previewApp(
        width: 320,
        textScale: 2,
        onNavigate: (_) {},
        plans: Stream.value(const [
          HomePreviewItem(
            title: 'A long title for our special evening together',
          ),
        ]),
        notes: Stream.value(const [
          HomePreviewItem(
            title: 'All the things I love about you',
            body: 'Your smile, your kindness, and the little moments we share',
          ),
        ]),
        memories: Stream.value(
          List.generate(
            6,
            (i) => HomePreviewItem(title: 'A very special memory together $i'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('A very special memory together 5'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.photo_outlined), findsNWidgets(6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a broken memory image falls back to a clickable placeholder', (
    tester,
  ) async {
    final destinations = <int>[];
    await tester.pumpWidget(
      previewApp(
        onNavigate: destinations.add,
        memories: Stream.value(const [
          HomePreviewItem(
            title: 'Our trip',
            photoUrl: 'https://example.invalid/missing.jpg',
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Our trip'));
    expect(destinations, [4]);
    expect(find.byIcon(Icons.photo_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
