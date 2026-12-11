import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_app_lock.dart';
import 'package:our_app/widgets/ourly_app_lock.dart';

class _FakeAuthenticator implements OurlyAppLockAuthenticator {
  _FakeAuthenticator({this.supported = true, List<bool>? results})
    : results = results ?? [true];

  bool supported;
  final List<bool> results;
  int calls = 0;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> authenticate() async {
    calls++;
    return results.isEmpty ? false : results.removeAt(0);
  }
}

class _MemoryStore implements OurlyAppLockStore {
  _MemoryStore() : enabled = false;
  bool enabled;
  int? delaySeconds = 0;

  @override
  Future<bool> readEnabled() async => enabled;

  @override
  Future<void> writeEnabled(bool value) async => enabled = value;

  @override
  Future<int?> readDelaySeconds() async => delaySeconds;

  @override
  Future<void> writeDelaySeconds(int? seconds) async => delaySeconds = seconds;
}

void main() {
  test(
    'enabling app lock authenticates before persisting the setting',
    () async {
      final auth = _FakeAuthenticator();
      final store = _MemoryStore();
      final lock = OurlyAppLock(authenticator: auth, store: store);

      await lock.initialize();
      expect(await lock.setEnabled(true), isTrue);
      expect(lock.enabled, isTrue);
      expect(lock.locked, isFalse);
      expect(store.enabled, isTrue);
      expect(auth.calls, 1);
    },
  );

  test('unsupported devices cannot enable app lock', () async {
    final store = _MemoryStore();
    final lock = OurlyAppLock(
      authenticator: _FakeAuthenticator(supported: false),
      store: store,
    );

    expect(await lock.setEnabled(true), isFalse);
    expect(lock.enabled, isFalse);
    expect(store.enabled, isFalse);
    expect(lock.error, contains('device screen lock'));
  });

  test(
    'background locks and authentication failure keeps content locked',
    () async {
      final auth = _FakeAuthenticator(results: [true, false, true]);
      final lock = OurlyAppLock(authenticator: auth, store: _MemoryStore());
      await lock.setEnabled(true);

      lock.handleLifecycle(AppLifecycleState.paused);
      expect(lock.locked, isTrue);
      expect(await lock.unlock(), isFalse);
      expect(lock.locked, isTrue);
      expect(await lock.unlock(), isTrue);
      expect(lock.locked, isFalse);
    },
  );

  test('external sign-in lifecycle does not trigger app locking', () async {
    final lock = OurlyAppLock(
      authenticator: _FakeAuthenticator(results: [true, true]),
      store: _MemoryStore(),
    );
    await lock.setEnabled(true);

    lock.beginExternalAuthentication();
    lock.beginExternalAuthentication();
    lock.handleLifecycle(AppLifecycleState.paused);
    expect(lock.locked, isFalse);
    lock.endExternalAuthentication();
    expect(lock.locked, isFalse);
    lock.endExternalAuthentication();
    expect(lock.locked, isFalse);
    lock.endExternalAuthentication();
    expect(lock.locked, isFalse);

    lock.handleLifecycle(AppLifecycleState.resumed);
    expect(await lock.unlock(), isTrue);
    expect(lock.locked, isFalse);
  });

  test('delayed lock only activates after the selected interval', () async {
    var now = DateTime(2026, 1, 1, 12);
    final store = _MemoryStore();
    final lock = OurlyAppLock(
      authenticator: _FakeAuthenticator(results: [true]),
      store: store,
      now: () => now,
    );
    await lock.setEnabled(true);
    await lock.setDelay(OurlyAppLockDelay.thirtySeconds);

    lock.handleLifecycle(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 29));
    lock.handleLifecycle(AppLifecycleState.resumed);
    expect(lock.locked, isFalse);

    lock.handleLifecycle(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 30));
    lock.handleLifecycle(AppLifecycleState.resumed);
    expect(lock.locked, isTrue);
    expect(store.delaySeconds, 30);
  });

  test('manual-only never background-locks but fresh launch does', () async {
    var now = DateTime(2026, 1, 1, 12);
    final store = _MemoryStore()
      ..enabled = true
      ..delaySeconds = null;
    final lock = OurlyAppLock(store: store, now: () => now);
    await lock.initialize();
    expect(lock.locked, isTrue);

    lock.locked = false;
    lock.handleLifecycle(AppLifecycleState.paused);
    now = now.add(const Duration(days: 1));
    lock.handleLifecycle(AppLifecycleState.resumed);
    expect(lock.locked, isFalse);
    lock.lockNow();
    expect(lock.locked, isTrue);
  });

  test('inactive lifecycle alone does not lock for system prompts', () async {
    final lock = OurlyAppLock(
      authenticator: _FakeAuthenticator(results: [true]),
      store: _MemoryStore(),
    );
    await lock.setEnabled(true);
    lock.handleLifecycle(AppLifecycleState.inactive);
    expect(lock.locked, isFalse);
  });

  testWidgets('lock overlay preserves the child screen state', (tester) async {
    final auth = _FakeAuthenticator(results: [true, true]);
    final lock = OurlyAppLock(authenticator: auth, store: _MemoryStore());
    await lock.setEnabled(true);

    await tester.pumpWidget(
      MaterialApp(
        home: OurlyAppLockGate(appLock: lock, child: const _Counter()),
      ),
    );
    await tester.tap(find.text('count 0'));
    await tester.pump();
    expect(find.text('count 1'), findsOneWidget);

    lock.handleLifecycle(AppLifecycleState.paused);
    await tester.pump();
    expect(find.text('Ourly is locked'), findsOneWidget);

    await lock.unlock();
    await tester.pump();
    expect(find.text('Ourly is locked'), findsNothing);
    expect(find.text('count 1'), findsOneWidget);
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int count = 0;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('count $count'),
  );
}
