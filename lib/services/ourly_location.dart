import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:math' as math;

class OurlyLocationFix {
  const OurlyLocationFix(
    this.latitude,
    this.longitude, {
    required this.updatedAt,
    this.accuracyMeters,
  });
  final double latitude, longitude;
  final DateTime updatedAt;
  final double? accuracyMeters;

  static OurlyLocationFix? fromData(Map<String, dynamic> data, DateTime now) {
    final updated = data['updatedAt'];
    final captured = data['capturedAt'];
    final latitude = data['latitude'];
    final longitude = data['longitude'];
    if (data['sharingEnabled'] != true ||
        updated is! Timestamp ||
        captured is! Timestamp ||
        latitude is! num ||
        longitude is! num)
      return null;
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180)
      return null;
    final updateAge = now.difference(updated.toDate());
    final captureAge = now.difference(captured.toDate());
    if (updateAge < const Duration(seconds: -30) ||
        updateAge >= const Duration(minutes: 6) ||
        captureAge < const Duration(seconds: -30) ||
        captureAge >= const Duration(minutes: 6))
      return null;
    return OurlyLocationFix(
      latitude.toDouble(),
      longitude.toDouble(),
      updatedAt: updated.toDate(),
      accuracyMeters: (data['accuracyMeters'] as num?)?.toDouble(),
    );
  }

  double distanceKmTo(OurlyLocationFix other) {
    const radiusKm = 6371.0;
    double radians(double degrees) => degrees * math.pi / 180;
    final dLat = radians(other.latitude - latitude);
    final dLon = radians(other.longitude - longitude);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(radians(latitude)) *
            math.cos(radians(other.latitude)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return radiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  String ageLabel(DateTime now) {
    final age = now.difference(updatedAt);
    if (age.inSeconds < 10) return 'updated just now';
    if (age.inSeconds < 60) return 'updated ${age.inSeconds}s ago';
    if (age.inMinutes < 2) return 'updated ${age.inMinutes}m ago';
    return 'updated ${age.inMinutes}m ago';
  }
}

String approximateDistanceLabel(double kilometers) {
  if (!kilometers.isFinite || kilometers < 0) return 'Distance unavailable';
  if (kilometers < .1) return 'Less than 100 m apart';
  if (kilometers < 1) return 'About ${(kilometers * 10).round() * 100} m apart';
  if (kilometers < 10) return 'About ${kilometers.toStringAsFixed(1)} km apart';
  return 'About ${kilometers.round()} km apart';
}

class OurlyHomeDistanceStatus {
  const OurlyHomeDistanceStatus(this.message, {this.available = false});

  final String message;
  final bool available;

  static OurlyHomeDistanceStatus fromLocations({
    required Map<String, Map<String, dynamic>> locations,
    required String uid,
    required String? partnerUid,
    required DateTime now,
  }) {
    if (partnerUid == null || partnerUid.isEmpty) {
      return const OurlyHomeDistanceStatus(
        'Connect with your partner to see your distance.',
      );
    }
    final ownData = locations[uid];
    final partnerData = locations[partnerUid];
    final mine = ownData == null
        ? null
        : OurlyLocationFix.fromData(ownData, now);
    final partner = partnerData == null
        ? null
        : OurlyLocationFix.fromData(partnerData, now);
    if (mine == null || partner == null) {
      final sharingDisabled =
          ownData?['sharingEnabled'] == false ||
          partnerData?['sharingEnabled'] == false;
      return OurlyHomeDistanceStatus(
        sharingDisabled
            ? 'Location sharing is off. Open the map to share when you choose.'
            : 'Waiting for fresh locations from both of you.',
      );
    }
    final oldest = mine.updatedAt.isBefore(partner.updatedAt) ? mine : partner;
    return OurlyHomeDistanceStatus(
      '${approximateDistanceLabel(mine.distanceKmTo(partner))} · ${oldest.ageLabel(now)}',
      available: true,
    );
  }
}

String? locationPermissionProblem(LocationPermission permission) =>
    switch (permission) {
      LocationPermission.deniedForever =>
        'Location permission is blocked. Open app settings to allow it.',
      LocationPermission.denied || LocationPermission.unableToDetermine =>
        'Location permission was declined. Your location stays private.',
      _ => null,
    };

enum OurlyLocationSharingState {
  checking,
  permissionRequired,
  permissionBlocked,
  backgroundPermissionRequired,
  consentRequired,
  starting,
  sharing,
  unavailable,
}

bool canResumeOurlyLocationSharing(
  bool consent,
  LocationPermission permission,
) =>
    consent &&
    (permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always);

bool hasOurlyBackgroundLocationPermission(LocationPermission permission) =>
    permission == LocationPermission.always ||
    ((kIsWeb || defaultTargetPlatform != TargetPlatform.android) &&
        permission == LocationPermission.whileInUse);

bool shouldKeepOurlySharingForLifecycle({
  required AppLifecycleState lifecycle,
  required bool consent,
  required bool backgroundPermission,
}) {
  // Lifecycle changes alone do not revoke an explicitly authorized foreground
  // service. Android still owns process/force-stop decisions.
  return consent && backgroundPermission;
}

class OurlyForegroundLocationSharing extends ChangeNotifier
    with WidgetsBindingObserver {
  OurlyForegroundLocationSharing._(this.uid, this.coupleId);

  static final _sessions = <String, OurlyForegroundLocationSharing>{};
  static String _sessionKey(String uid, String coupleId) => '$coupleId/$uid';
  static String consentKey(String uid, String coupleId) =>
      'partnerLocationSharing.$uid.$coupleId';
  static const _nativeChannel = MethodChannel('ourly/live_location');

  static OurlyForegroundLocationSharing obtain(String uid, String coupleId) {
    final key = _sessionKey(uid, coupleId);
    final session = _sessions.putIfAbsent(
      key,
      () => OurlyForegroundLocationSharing._(uid, coupleId),
    );
    session._owners++;
    return session;
  }

  static OurlyForegroundLocationSharing? find(String uid, String coupleId) =>
      _sessions[_sessionKey(uid, coupleId)];

  static Future<void> stopForUser(String uid) async {
    final matching = _sessions.values.where((session) => session.uid == uid);
    await Future.wait(matching.map((session) => session.stop()));
    final preferences = await SharedPreferences.getInstance();
    final prefix = 'partnerLocationSharing.$uid.';
    for (final key in preferences.getKeys().where(
      (key) => key.startsWith(prefix),
    )) {
      await preferences.remove(key);
    }
  }

  final String uid, coupleId;
  int _owners = 0, _generation = 0;
  bool _initialized = false,
      _released = false,
      _consent = false,
      _writePending = false;
  DateTime? _lastWrite;
  StreamSubscription<Position>? _positions;
  StreamSubscription<ServiceStatus>? _services;
  StreamSubscription<User?>? _auth;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _couple;
  Timer? _heartbeat;
  OurlyLocationSharingState state = OurlyLocationSharingState.checking;

  bool get consent => _consent;
  bool get isSharing => state == OurlyLocationSharingState.sharing;

  DocumentReference<Map<String, dynamic>> get _location => FirebaseFirestore
      .instance
      .collection('couples')
      .doc(coupleId)
      .collection('liveLocations')
      .doc(uid);

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    final preferences = await SharedPreferences.getInstance();
    if (_released) return;
    _consent = preferences.getBool(consentKey(uid, coupleId)) ?? false;
    _auth = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user?.uid != uid) unawaited(_revokeLocally());
    });
    _couple = FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .snapshots()
        .listen((snapshot) {
          final members = (snapshot.data()?['memberIds'] as List?) ?? const [];
          if (!snapshot.exists || !members.contains(uid)) {
            unawaited(_revokeLocally());
          }
        });
    await _evaluate(resume: true);
  }

  Future<void> _evaluate({required bool resume}) async {
    if (_released || FirebaseAuth.instance.currentUser?.uid != uid) return;
    state = OurlyLocationSharingState.checking;
    notifyListeners();
    if (!await Geolocator.isLocationServiceEnabled()) {
      state = OurlyLocationSharingState.unavailable;
      notifyListeners();
      return;
    }
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.deniedForever) {
      state = OurlyLocationSharingState.permissionBlocked;
    } else if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      state = OurlyLocationSharingState.permissionRequired;
    } else if (!hasOurlyBackgroundLocationPermission(permission)) {
      state = OurlyLocationSharingState.backgroundPermissionRequired;
    } else if (!_consent) {
      state = OurlyLocationSharingState.consentRequired;
    } else if (resume) {
      await _startSession();
      return;
    }
    notifyListeners();
  }

  Future<void> share() async {
    if (state == OurlyLocationSharingState.starting || isSharing) return;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (!canResumeOurlyLocationSharing(true, permission)) {
      state = permission == LocationPermission.deniedForever
          ? OurlyLocationSharingState.permissionBlocked
          : OurlyLocationSharingState.permissionRequired;
      notifyListeners();
      return;
    }
    if (!hasOurlyBackgroundLocationPermission(permission)) {
      state = OurlyLocationSharingState.backgroundPermissionRequired;
      notifyListeners();
      return;
    }
    _consent = true;
    await (await SharedPreferences.getInstance()).setBool(
      consentKey(uid, coupleId),
      true,
    );
    await _startSession();
  }

  Future<void> _startSession() async {
    if (_released || isSharing || _positions != null) return;
    final generation = ++_generation;
    state = OurlyLocationSharingState.starting;
    notifyListeners();
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await _nativeChannel.invokeMethod<void>('start', {
          'uid': uid,
          'coupleId': coupleId,
        });
        if (!_current(generation)) return;
        state = OurlyLocationSharingState.sharing;
        notifyListeners();
        return;
      }
      final initial = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      );
      if (!_current(generation)) return;
      await _publish(initial, generation);
      if (!_current(generation)) return;
      final settings =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(
              accuracy: LocationAccuracy.medium,
              distanceFilter: 25,
              intervalDuration: const Duration(seconds: 30),
              maxUpdateAge: const Duration(seconds: 30),
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'Ourly location sharing is on',
                notificationText: 'Sharing your location with your partner. Open Ourly to stop.',
                notificationChannelName: 'Partner location sharing',
                notificationIcon: AndroidResource(name: 'ic_notification'),
                setOngoing: true,
              ),
            )
          : const LocationSettings(
              accuracy: LocationAccuracy.medium,
              distanceFilter: 25,
            );
      _positions = Geolocator.getPositionStream(locationSettings: settings)
          .listen(
            (position) => unawaited(_publish(position, generation)),
            onError: (_) => unawaited(_pause(clearRemote: false)),
          );
      if (!kIsWeb) {
        _services = Geolocator.getServiceStatusStream().listen((service) {
          if (service == ServiceStatus.disabled) {
            unawaited(_pause(clearRemote: true));
          }
        });
      }
      _heartbeat = Timer.periodic(const Duration(minutes: 5), (_) {
        unawaited(_refresh(generation));
      });
      state = OurlyLocationSharingState.sharing;
    } catch (_) {
      state = OurlyLocationSharingState.unavailable;
    }
    notifyListeners();
  }

  bool _current(int generation) =>
      !_released &&
      generation == _generation &&
      _consent &&
      FirebaseAuth.instance.currentUser?.uid == uid;

  Future<void> _refresh(int generation) async {
    if (!_current(generation) || !isSharing) return;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      );
      await _publish(position, generation);
    } catch (_) {}
  }

  Future<void> _publish(Position position, int generation) async {
    final now = DateTime.now();
    if (!_current(generation) ||
        _writePending ||
        now.difference(position.timestamp) > const Duration(seconds: 60) ||
        (_lastWrite != null &&
            now.difference(_lastWrite!) < const Duration(seconds: 20))) {
      return;
    }
    _writePending = true;
    try {
      await _writeWithRetry({
        'sharingEnabled': true,
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracyMeters': position.accuracy,
        'capturedAt': Timestamp.fromDate(position.timestamp),
        'updatedAt': FieldValue.serverTimestamp(),
      }, generation);
      _lastWrite = now;
    } finally {
      _writePending = false;
    }
  }

  Future<void> _writeWithRetry(
    Map<String, Object?> data,
    int generation,
  ) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3 && _current(generation); attempt++) {
      try {
        await _location.set(data).timeout(const Duration(seconds: 15));
        return;
      } catch (error) {
        lastError = error;
        if (attempt < 2) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
        }
      }
    }
    if (lastError != null && _current(generation)) throw lastError;
  }

  Future<void> stop() async {
    _consent = false;
    await (await SharedPreferences.getInstance()).setBool(
      consentKey(uid, coupleId),
      false,
    );
    await _pause(clearRemote: true);
    state = OurlyLocationSharingState.consentRequired;
    notifyListeners();
  }

  Future<void> _revokeLocally() async {
    _consent = false;
    await (await SharedPreferences.getInstance()).setBool(
      consentKey(uid, coupleId),
      false,
    );
    await _pause(clearRemote: FirebaseAuth.instance.currentUser?.uid == uid);
    state = OurlyLocationSharingState.consentRequired;
    notifyListeners();
  }

  Future<void> _pause({required bool clearRemote}) async {
    ++_generation;
    _heartbeat?.cancel();
    _heartbeat = null;
    await _positions?.cancel();
    await _services?.cancel();
    _positions = null;
    _services = null;
    _lastWrite = null;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _nativeChannel.invokeMethod<void>('stop', {
          'uid': uid,
          'coupleId': coupleId,
        });
      } catch (_) {}
      return;
    }
    if (clearRemote && FirebaseAuth.instance.currentUser?.uid == uid) {
      try {
        await _location.set({
          'sharingEnabled': false,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } catch (_) {}
    }
  }

  Future<void> openSettings() => Geolocator.openAppSettings();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_evaluate(resume: _consent));
    }
  }

  Future<void> release() async {
    if (--_owners > 0) return;
    _owners = 0;
    if (_consent) return;
    _released = true;
    _sessions.remove(_sessionKey(uid, coupleId));
    WidgetsBinding.instance.removeObserver(this);
    await _auth?.cancel();
    await _couple?.cancel();
    await _pause(clearRemote: true);
  }
}
