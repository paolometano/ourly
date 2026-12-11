import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class OurlyAppLockAuthenticator {
  Future<bool> isSupported();
  Future<bool> authenticate();
}

class _DeviceAuthenticator implements OurlyAppLockAuthenticator {
  _DeviceAuthenticator(this._auth);
  final LocalAuthentication _auth;

  @override
  Future<bool> isSupported() => _auth.isDeviceSupported();

  @override
  Future<bool> authenticate() => _auth.authenticate(
    localizedReason: 'Unlock Ourly to continue',
    biometricOnly: false,
    persistAcrossBackgrounding: true,
  );
}

abstract interface class OurlyAppLockStore {
  Future<bool> readEnabled();
  Future<void> writeEnabled(bool enabled);
  Future<int?> readDelaySeconds();
  Future<void> writeDelaySeconds(int? seconds);
}

class _PreferencesAppLockStore implements OurlyAppLockStore {
  static const _key = 'security.appLockEnabled';
  static const _delayKey = 'security.appLockDelaySeconds';

  @override
  Future<bool> readEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_key) ?? false;

  @override
  Future<void> writeEnabled(bool enabled) async {
    await (await SharedPreferences.getInstance()).setBool(_key, enabled);
  }

  @override
  Future<int?> readDelaySeconds() async {
    final stored = (await SharedPreferences.getInstance()).getInt(_delayKey);
    return stored == -1 ? null : stored ?? 0;
  }

  @override
  Future<void> writeDelaySeconds(int? seconds) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_delayKey, seconds ?? -1);
  }
}

enum OurlyAppLockDelay {
  immediately(0, 'Immediately'),
  fiveSeconds(5, '5 seconds'),
  tenSeconds(10, '10 seconds'),
  fifteenSeconds(15, '15 seconds'),
  twentySeconds(20, '20 seconds'),
  thirtySeconds(30, '30 seconds'),
  oneMinute(60, '1 minute'),
  fiveMinutes(300, '5 minutes'),
  manually(null, 'Only when manually locked');

  const OurlyAppLockDelay(this.seconds, this.label);
  final int? seconds;
  final String label;

  static OurlyAppLockDelay fromSeconds(int? seconds) => values.firstWhere(
    (value) => value.seconds == seconds,
    orElse: () => immediately,
  );
}

/// A device-local privacy lock that leaves Firebase auth and navigation intact.
class OurlyAppLock extends ChangeNotifier {
  OurlyAppLock({
    OurlyAppLockAuthenticator? authenticator,
    OurlyAppLockStore? store,
    DateTime Function()? now,
  }) : _authenticator =
           authenticator ?? _DeviceAuthenticator(LocalAuthentication()),
       _store = store ?? _PreferencesAppLockStore(),
       _now = now ?? DateTime.now;

  static final instance = OurlyAppLock();
  final OurlyAppLockAuthenticator _authenticator;
  final OurlyAppLockStore _store;
  final DateTime Function() _now;

  bool enabled = false;
  bool locked = false;
  bool authenticating = false;
  OurlyAppLockDelay delay = OurlyAppLockDelay.immediately;
  String? error;
  int _externalAuthenticationDepth = 0;
  bool _backgrounded = false;
  DateTime? _backgroundedAt;

  Future<void> initialize() async {
    enabled = await _store.readEnabled();
    delay = OurlyAppLockDelay.fromSeconds(await _store.readDelaySeconds());
    // A fresh process launch always locks, including manual-only mode.
    locked = enabled;
    notifyListeners();
  }

  Future<void> setDelay(OurlyAppLockDelay value) async {
    delay = value;
    await _store.writeDelaySeconds(value.seconds);
    notifyListeners();
  }

  void lockNow() {
    if (!enabled || locked) return;
    locked = true;
    notifyListeners();
  }

  Future<bool> setEnabled(bool value) async {
    error = null;
    if (!value) {
      enabled = false;
      locked = false;
      await _store.writeEnabled(false);
      notifyListeners();
      return true;
    }
    if (!await _authenticator.isSupported()) {
      error = 'Set up a device screen lock before enabling App Lock.';
      notifyListeners();
      return false;
    }
    if (!await _authenticate()) return false;
    enabled = true;
    locked = false;
    await _store.writeEnabled(true);
    notifyListeners();
    return true;
  }

  void handleLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _backgrounded = true;
      if (!enabled || _externalAuthenticationDepth > 0) return;
      _backgroundedAt ??= _now();
      if (delay == OurlyAppLockDelay.immediately) lockNow();
    } else if (state == AppLifecycleState.resumed) {
      _backgrounded = false;
      final started = _backgroundedAt;
      _backgroundedAt = null;
      if (!enabled || locked || _externalAuthenticationDepth > 0) return;
      final seconds = delay.seconds;
      if (seconds != null &&
          started != null &&
          !_now().isBefore(started.add(Duration(seconds: seconds)))) {
        lockNow();
      }
    }
  }

  void beginExternalAuthentication() {
    _externalAuthenticationDepth++;
    _backgroundedAt = null;
  }

  void endExternalAuthentication() {
    if (_externalAuthenticationDepth == 0) return;
    _externalAuthenticationDepth--;
    // System authentication and permission UI must not count as app absence.
    if (_externalAuthenticationDepth == 0 && _backgrounded) {
      _backgroundedAt = _now();
    }
  }

  Future<bool> unlock() async {
    if (!enabled) {
      locked = false;
      notifyListeners();
      return true;
    }
    if (!locked) return true;
    final authenticated = await _authenticate();
    if (authenticated) {
      locked = false;
      notifyListeners();
    }
    return authenticated;
  }

  Future<bool> _authenticate() async {
    if (authenticating) return false;
    authenticating = true;
    error = null;
    notifyListeners();
    try {
      final result = await _authenticator.authenticate();
      if (!result) error = 'Authentication was cancelled.';
      return result;
    } on LocalAuthException catch (exception) {
      error = switch (exception.code) {
        LocalAuthExceptionCode.noBiometricHardware ||
        LocalAuthExceptionCode.noBiometricsEnrolled =>
          'Set up biometrics or a device screen lock, then try again.',
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout => 'Device authentication is temporarily locked. Use your device credential or try again later.',
        _ => 'Device authentication is unavailable right now.',
      };
      return false;
    } catch (_) {
      error = 'Device authentication is unavailable right now.';
      return false;
    } finally {
      authenticating = false;
      notifyListeners();
    }
  }
}
