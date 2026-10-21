import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_startup.dart';

const _app = MaterialApp(home: Scaffold(body: Text('App is open')));

void main() {
  testWidgets('draws a loading screen before initialization completes', (
    tester,
  ) async {
    final core = Completer<void>();
    await tester.pumpWidget(
      OurlyStartup(initialize: () => core.future, child: _app),
    );
    expect(find.text('Opening our space...'), findsOneWidget);
    expect(find.text('App is open'), findsNothing);
    core.complete();
    await tester.pumpAndSettle();
    expect(find.text('App is open'), findsOneWidget);
  });

  testWidgets('plugin failure shows a centered retry and recovers', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      OurlyStartup(
        initialize: () async {
          if (++attempts == 1) {
            throw PlatformException(code: 'NoSuchMethodError');
          }
        },
        child: _app,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to start Ourly. Please try again.'),
      findsOneWidget,
    );
    expect(tester.getCenter(find.text('Try again')).dx, closeTo(400, 1));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('App is open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('timeout retry reuses the pending initialization', (
    tester,
  ) async {
    final core = Completer<void>();
    var attempts = 0;
    await tester.pumpWidget(
      OurlyStartup(
        timeout: const Duration(seconds: 1),
        initialize: () {
          attempts++;
          return core.future;
        },
        child: _app,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(attempts, 1);
    core.complete();
    await tester.pumpAndSettle();
    expect(find.text('App is open'), findsOneWidget);
  });

  testWidgets('slow or failed notifications cannot block the app', (
    tester,
  ) async {
    final notifications = Completer<void>();
    var notificationStarts = 0;
    await tester.pumpWidget(
      OurlyStartup(
        initialize: () async {},
        afterStartup: () {
          notificationStarts++;
          return notifications.future;
        },
        child: _app,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('App is open'), findsOneWidget);
    expect(notificationStarts, 1);
    notifications.completeError(PlatformException(code: 'notification-error'));
    await tester.pumpAndSettle();
    expect(find.text('App is open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
