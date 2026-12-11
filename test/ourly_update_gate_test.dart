import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:our_app/services/ourly_updates.dart';
import 'package:our_app/widgets/ourly_update_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Map<String, dynamic> metadata({bool required = false}) => {
    'latest_version': '1.0.5',
    'latest_build': 6,
    'minimum_supported_build': required ? 5 : 0,
    'required': required,
    'apk_url': 'https://drive.google.com/file/d/fixture/view',
    'sha256': 'a' * 64,
    'release_notes': 'UI test fixture',
  };
  Future<void> settleUpdateCheck(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester,
    http.Client client, {
    DateTime Function()? now,
    String installedVersion = '1.0.3',
    int installedBuild = 4,
  }) async {
    final service = OurlyUpdateService(
      manifestUrl: 'https://release.example.test/release.json',
      clientFactory: () => client,
      now: now,
      readInstalled: () async => InstalledOurly(
        installedVersion,
        installedBuild,
        'com.example.our_app',
        36,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: OurlyUpdateGate(
          service: service,
          supportsApkUpdates: true,
          child: const Scaffold(body: Text('Login remains available')),
        ),
      ),
    );
    await settleUpdateCheck(tester);
  }

  testWidgets(
    'optional Later prevents automatic repeat on resume; manual checking can reopen',
    (tester) async {
      var now = DateTime.utc(2026);
      await mount(
        tester,
        MockClient((_) async => http.Response(jsonEncode(metadata()), 200)),
        now: () => now,
      );
      expect(find.text('A new Ourly is ready'), findsOneWidget);
      expect(find.text('Latest: 1.0.5 (build 6)'), findsOneWidget);
      expect(find.text('Installed: 1.0.3 (build 4)'), findsOneWidget);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      now = now.add(const Duration(hours: 6));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settleUpdateCheck(tester);
      expect(find.text('A new Ourly is ready'), findsNothing);
      OurlyUpdateGate.requestCheck();
      await settleUpdateCheck(tester);
      expect(find.text('A new Ourly is ready'), findsOneWidget);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('Build 7 receives the optional Build 8 update prompt', (
    tester,
  ) async {
    final value = metadata()
      ..['latest_version'] = '2.0.3'
      ..['latest_build'] = 8;
    await mount(
      tester,
      MockClient((_) async => http.Response(jsonEncode(value), 200)),
      installedVersion: '2.0.2',
      installedBuild: 7,
    );
    expect(find.text('A new Ourly is ready'), findsOneWidget);
    expect(find.text('Latest: 2.0.3 (build 8)'), findsOneWidget);
    expect(find.text('Installed: 2.0.2 (build 7)'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });
  testWidgets(
    'mandatory dialog has no Later, blocks back, and supports release recheck',
    (tester) async {
      var value = metadata(required: true);
      await mount(
        tester,
        MockClient((_) async => http.Response(jsonEncode(value), 200)),
      );
      expect(find.text('Ourly update required'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Ourly update required'), findsOneWidget);
      value = {'enabled': false};
      await tester.tap(find.text('Check again'));
      await settleUpdateCheck(tester);
      expect(find.text('Ourly update required'), findsNothing);
      expect(find.text('Login remains available'), findsOneWidget);
    },
  );
  testWidgets(
    'offline startup keeps login accessible; manual check explains failure',
    (tester) async {
      await mount(
        tester,
        MockClient((_) async => throw const SocketException('offline')),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Login remains available'), findsOneWidget);
      OurlyUpdateGate.requestCheck();
      await settleUpdateCheck(tester);
      expect(find.textContaining('Check your connection'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('current release does not prompt automatically', (tester) async {
    final value = metadata()..['latest_build'] = 4;
    await mount(
      tester,
      MockClient((_) async => http.Response(jsonEncode(value), 200)),
    );
    expect(find.byType(AlertDialog), findsNothing);
    OurlyUpdateGate.requestCheck();
    await settleUpdateCheck(tester);
    expect(find.textContaining('You are up to date'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });
}
