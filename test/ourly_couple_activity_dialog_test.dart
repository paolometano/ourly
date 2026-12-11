import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:our_app/widgets/ourly_couple_activities_page.dart';

void main() {
  Widget host({
    required bool bucket,
    Map<String, dynamic>? initialData,
    ValueChanged<List<String>>? onAccepted,
    Future<XFile?> Function()? pickImage,
  }) {
    return MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () => bucket
                ? showOurlyBucketEditor(
                    context,
                    null,
                    initialData: initialData,
                    onAccepted: onAccepted,
                    pickImage: pickImage,
                  )
                : showOurlyMilestoneEditor(
                    context,
                    null,
                    initialData: initialData,
                    onAccepted: onAccepted,
                  ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester, Widget widget) async {
    await tester.pumpWidget(widget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('add milestone and bucket dialogs cancel without writes', (
    tester,
  ) async {
    for (final bucket in [false, true]) {
      var saves = 0;
      await open(tester, host(bucket: bucket, onAccepted: (_) => saves++));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(saves, 0);
    }
  });

  testWidgets('edit milestone and bucket dialogs cancel without writes', (
    tester,
  ) async {
    final date = Timestamp.fromDate(DateTime.utc(2026, 10, 24));
    for (final bucket in [false, true]) {
      var saves = 0;
      await open(
        tester,
        host(
          bucket: bucket,
          initialData: bucket
              ? {
                  'title': 'Trip',
                  'description': 'Together',
                  'category': 'travel',
                  'targetDate': date,
                }
              : {
                  'title': 'First date',
                  'description': 'Dinner',
                  'type': 'firstDate',
                  'date': date,
                  'memoryId': '',
                },
          onAccepted: (_) => saves++,
        ),
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(saves, 0);
    }
  });

  testWidgets('both dialogs return entered values on Save', (tester) async {
    for (final bucket in [false, true]) {
      List<String>? saved;
      await open(
        tester,
        host(bucket: bucket, onAccepted: (value) => saved = value),
      );
      await tester.enterText(find.byType(TextField).first, 'A shared plan');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saved?.first, 'A shared plan');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('repeated cancel and system Back dispose dialogs safely', (
    tester,
  ) async {
    await tester.pumpWidget(host(bucket: false));
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('barrier and keyboard-open cancellation are safe', (
    tester,
  ) async {
    await open(tester, host(bucket: false));
    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Typing');
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('Add milestone'), findsNothing);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).first);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('bucket cancellation after image selection is safe', (
    tester,
  ) async {
    var saves = 0;
    await open(
      tester,
      host(
        bucket: true,
        onAccepted: (_) => saves++,
        pickImage: () async => XFile('selected.jpg'),
      ),
    );
    await tester.tap(find.text('Add or keep photo'));
    await tester.pump();
    expect(find.text('selected.jpg'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(saves, 0);
  });
}
