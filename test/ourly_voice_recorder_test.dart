import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:our_app/widgets/ourly_voice_recorder.dart';
import 'package:record/record.dart';

class _FakeVoiceRecorderDriver implements OurlyVoiceRecorderDriver {
  _FakeVoiceRecorderDriver({this.permission = true});

  bool permission;
  int permissionRequests = 0;
  int starts = 0;
  int stops = 0;
  int cancellations = 0;
  String? lastPath;
  final StreamController<Amplitude> _amplitudes =
      StreamController<Amplitude>.broadcast();

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<void> start(String path) async {
    starts++;
    lastPath = path;
  }

  @override
  Future<String?> stop() async {
    stops++;
    return lastPath;
  }

  @override
  Future<void> cancel() {
    cancellations++;
    return Future<void>.value();
  }

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) => _amplitudes.stream;

  @override
  Future<void> dispose() async {
    await _amplitudes.close();
  }
}

Future<void> _openRecorder(
  WidgetTester tester,
  _FakeVoiceRecorderDriver driver, {
  Future<void> Function(XFile)? onSend,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => OurlyVoiceRecorder(
                driver: driver,
                recordingPathOverride: '/temporary/voice-test.m4a',
                onSend: onSend ?? (_) async {},
              ),
            ),
            child: const Text('Open recorder'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open recorder'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('starts recording immediately when recorder opens', (
    tester,
  ) async {
    final driver = _FakeVoiceRecorderDriver();
    await _openRecorder(tester, driver);

    expect(driver.permissionRequests, 1);
    expect(driver.starts, 1);
    expect(find.text('Recording · 0s / 120s'), findsOneWidget);
    expect(find.text('Start recording'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('denied permission shows an error and retry starts after grant', (
    tester,
  ) async {
    final driver = _FakeVoiceRecorderDriver(permission: false);
    await _openRecorder(tester, driver);

    expect(driver.starts, 0);
    expect(
      find.textContaining('Microphone permission was denied'),
      findsOneWidget,
    );

    driver.permission = true;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();

    expect(driver.permissionRequests, 2);
    expect(driver.starts, 1);
    expect(find.text('Recording · 0s / 120s'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'repeated permission/retry taps cannot start duplicate sessions',
    (tester) async {
      final permission = Completer<bool>();
      final driver = _DelayedRetryDriver(permission.future);
      await _openRecorder(tester, driver);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text('Starting recording...'), findsOneWidget);
      expect(driver.starts, 0);
      permission.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump();

      expect(driver.starts, 1);
      expect(driver.permissionRequests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('lock prevents slide cancellation; unlocking allows cancel', (
    tester,
  ) async {
    final driver = _FakeVoiceRecorderDriver();
    await _openRecorder(tester, driver);

    await tester.tap(find.byTooltip('Lock recording'));
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey('voice-recording-slide-cancel')),
      const Offset(-160, 0),
    );
    await tester.pump();
    expect(driver.cancellations, 0);
    expect(find.text('Recording locked'), findsOneWidget);

    await tester.tap(find.byTooltip('Unlock recording'));
    await tester.pump();
    expect(find.text('← Slide to cancel'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('voice-recording-slide-cancel')),
      const Offset(-160, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(driver.cancellations, 1);
    expect(find.text('Recording · 0s / 120s'), findsNothing);
  });

  testWidgets('backgrounding discards recording and resumes safely', (
    tester,
  ) async {
    final driver = _FakeVoiceRecorderDriver();
    await _openRecorder(tester, driver);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(driver.cancellations, 1);

    // Flutter does not draw frames while paused, so verify the safe stopped
    // state after the app is eligible to render again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.textContaining('Recording ·'), findsNothing);
    expect(driver.starts, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('stopping opens preview controls without automatically sending', (
    tester,
  ) async {
    var sendCount = 0;
    final driver = _FakeVoiceRecorderDriver();
    await _openRecorder(
      tester,
      driver,
      onSend: (_) async {
        sendCount++;
      },
    );

    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Stop & preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();

    expect(driver.stops, 1);
    expect(find.textContaining('Preview ·'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
    expect(sendCount, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _DelayedRetryDriver extends _FakeVoiceRecorderDriver {
  _DelayedRetryDriver(this._permission) : super(permission: false);

  final Future<bool> _permission;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (permissionRequests == 1) return false;
    return _permission;
  }
}
