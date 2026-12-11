import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';

import '../services/ourly_home_locations.dart';
import '../services/ourly_location.dart';
import '../services/ourly_preferences.dart';
import 'ourly_home_map_view.dart';

/// Displays the shared 24/7 location session; it never starts a second publisher.
class OurlyLiveMapPage extends StatefulWidget {
  const OurlyLiveMapPage({
    super.key,
    required this.uid,
    required this.coupleId,
  });
  final String uid, coupleId;

  @override
  State<OurlyLiveMapPage> createState() => _OurlyLiveMapPageState();
}

class _OurlyLiveMapPageState extends State<OurlyLiveMapPage>
    with WidgetsBindingObserver {
  Color get _pink => OurlyPreferences.instance.chatAccentColor;
  late final CollectionReference<Map<String, dynamic>> _locations;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream;
  StreamSubscription<Position>? _positions;
  StreamSubscription<ServiceStatus>? _services;
  StreamSubscription<User?>? _auth;
  Timer? _clock;
  Timer? _heartbeat;
  OurlyForegroundLocationSharing? _sharedSession;
  Future<void> _writes = Future<void>.value();
  bool _sharing = false, _busy = false;
  bool _disposed = false;
  int _generation = 0;
  DateTime? _lastWrite;
  String? _mapError;
  String _status = 'Your location is private. Tap Share my location to begin.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locations = FirebaseFirestore.instance
        .collection('couples')
        .doc(widget.coupleId)
        .collection('liveLocations');
    _stream = _locations.snapshots();
    _sharedSession = OurlyForegroundLocationSharing.obtain(
      widget.uid,
      widget.coupleId,
    )..addListener(_sharedSessionChanged);
    unawaited(_sharedSession!.initialize());
    _auth = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user?.uid != widget.uid) unawaited(_stop());
    });
    // Rebuild to expire stale markers even without another Firestore event.
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  bool get _activelySharing => _sharedSession?.isSharing ?? _sharing;

  bool get _sharingBusy {
    final state = _sharedSession?.state;
    return _busy ||
        state == OurlyLocationSharingState.checking ||
        state == OurlyLocationSharingState.starting;
  }

  String get _sharingStatus {
    final session = _sharedSession;
    if (session == null) return _status;
    return switch (session.state) {
      OurlyLocationSharingState.checking => 'Checking location permissions…',
      OurlyLocationSharingState.permissionRequired =>
        'Allow location access to share with your partner.',
      OurlyLocationSharingState.permissionBlocked =>
        'Location permission is blocked. Open app settings to allow it.',
      OurlyLocationSharingState.backgroundPermissionRequired => 'Allow background location in app settings to keep sharing when Ourly is minimized.',
      OurlyLocationSharingState.consentRequired =>
        'Your location is private. Tap Start Sharing when you are ready.',
      OurlyLocationSharingState.starting => 'Starting live location sharing…',
      OurlyLocationSharingState.sharing =>
        'Live location sharing is on. Tap Stop Sharing to turn it off.',
      OurlyLocationSharingState.unavailable => 'Location sharing is unavailable. Check location permission, GPS, and internet.',
    };
  }

  void _sharedSessionChanged() {
    if (mounted) setState(() {});
  }

  void _toggleSharing() {
    final shared = _sharedSession;
    if (shared != null) {
      if (shared.isSharing) {
        unawaited(shared.stop());
      } else if (shared.state ==
              OurlyLocationSharingState.backgroundPermissionRequired ||
          shared.state == OurlyLocationSharingState.permissionBlocked) {
        unawaited(_openSettings(app: true));
      } else {
        unawaited(_confirmStart(shared));
      }
    } else {
      unawaited(_sharing ? _stop() : _start());
    }
  }

  Future<void> _confirmStart(OurlyForegroundLocationSharing sharing) async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start live location sharing?'),
        content: const Text(
          'Ourly will request precise location and, on Android, background '
          'location so updates can continue while the app is minimized or '
          'the screen is locked. Android shows a persistent notification. '
          'Force-stop or revoked permission stops updates.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed == true) await sharing.share();
  }

  bool _current(int generation) =>
      !_disposed &&
      mounted &&
      generation == _generation &&
      FirebaseAuth.instance.currentUser?.uid == widget.uid;

  void _message(String text) {
    if (!_disposed && mounted) setState(() => _status = text);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _sharing) {
      unawaited(
        _stop(message: 'Sharing stopped. Tap Share my location to resume.'),
      );
    }
  }

  Future<void> _start() async {
    if (_busy || _sharing) return;
    final generation = ++_generation;
    setState(() => _busy = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _message('Turn on your phone location, then tap Share my location.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (!_current(generation)) return;
      final permissionProblem = locationPermissionProblem(permission);
      if (permissionProblem != null) {
        _message(permissionProblem);
        return;
      }
      // Permission prompts can temporarily inactivate the app. Do not start
      // collection until permission returns and the app is foreground again.
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _message('Return to the app, then tap Share my location.');
        return;
      }
      setState(() {
        _sharing = true;
        _status = 'Finding your location…';
        _lastWrite = null;
      });
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) {
        unawaited(_refreshStationaryLocation(generation));
      });
      if (!kIsWeb)
        _services = Geolocator.getServiceStatusStream().listen((status) {
          if (status == ServiceStatus.disabled) {
            unawaited(
              _stop(message: 'Sharing stopped because phone location is off.'),
            );
          }
        });
      _positions =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              distanceFilter: 25,
            ),
          ).listen(
            (position) => _publish(position, generation),
            onError: (Object error) {
              unawaited(
                _stop(
                  message:
                      'Location unavailable. Tap Share my location to retry.',
                ),
              );
            },
          );
    } catch (_) {
      await _stop(
        message: 'Unable to start location. Check permission and GPS.',
      );
    } finally {
      if (!_disposed && mounted) setState(() => _busy = false);
    }
  }

  void _publish(Position position, int generation) {
    if (!_current(generation) || !_sharing) return;
    final now = DateTime.now();
    if (now.difference(position.timestamp).inSeconds > 60) return;
    if (_lastWrite != null && now.difference(_lastWrite!).inSeconds < 20)
      return;
    _lastWrite = now;
    // One write in flight. A stop is queued after any pending location write.
    _writes = _writes.then((_) async {
      if (!_current(generation) || !_sharing) return;
      try {
        await _locations.doc(widget.uid).set({
          'sharingEnabled': true,
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracyMeters': position.accuracy,
          'capturedAt': Timestamp.fromDate(position.timestamp),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        if (_current(generation) && _sharing) {
          _message(
            'Sharing while this map is open. Updates after meaningful movement.',
          );
        }
      } catch (_) {
        if (_current(generation)) {
          unawaited(
            _stop(
              message: 'Sharing stopped. Check internet and Firestore rules.',
            ),
          );
        }
      }
    });
  }

  Future<void> _refreshStationaryLocation(int generation) async {
    if (!_current(generation) || !_sharing) return;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      );
      _publish(position, generation);
    } catch (_) {
      // The normal position stream and service listener own user-facing errors.
    }
  }

  Future<void> _stop({
    String message = 'Sharing stopped on this phone. Clearing your shared pin…',
  }) {
    final wasSharing = _sharing;
    ++_generation;
    _sharing = false;
    _heartbeat?.cancel();
    _heartbeat = null;
    unawaited(_positions?.cancel());
    unawaited(_services?.cancel());
    _positions = null;
    _services = null;
    _message(message);
    if (!wasSharing) return _writes;
    _writes = _writes.then((_) async {
      if (FirebaseAuth.instance.currentUser?.uid != widget.uid) return;
      try {
        // Replacement removes coordinates rather than keeping location history.
        await _locations.doc(widget.uid).set({
          'sharingEnabled': false,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        _message('Sharing stopped. Your location is private.');
      } catch (_) {
        _message(
          'Sharing stopped on this phone. The remote marker will expire automatically.',
        );
      }
    });
    return _writes;
  }

  Future<void> _openSettings({bool app = false}) async {
    try {
      final opened = app
          ? await Geolocator.openAppSettings()
          : await Geolocator.openLocationSettings();
      if (!opened)
        _message(
          'Settings are unavailable here. Use your device or browser settings.',
        );
    } catch (_) {
      _message('Open your device settings to change location permission.');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _heartbeat?.cancel();
    _sharedSession?.removeListener(_sharedSessionChanged);
    if (_sharedSession != null) unawaited(_sharedSession!.release());
    unawaited(_auth?.cancel());
    unawaited(_stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    appBar: AppBar(title: const OurlyText('Our live map')),
    body: SafeArea(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          final now = DateTime.now();
          final fixes = <String, OurlyLocationFix>{};
          final stale = <String, Timestamp>{};
          final livePins = <String, OurlyHomePin>{};
          for (final doc in snapshot.data?.docs ?? []) {
            final fix = OurlyLocationFix.fromData(doc.data(), now);
            final valid =
                fix != null && (doc.id != widget.uid || _activelySharing);
            if (valid) {
              fixes[doc.id] = fix;
              livePins[doc.id] = OurlyHomePin(
                uid: doc.id,
                latitude: fix.latitude,
                longitude: fix.longitude,
                shared: true,
                updatedAt: fix.updatedAt,
              );
            } else {
              final updatedAt = doc.data()['updatedAt'];
              if (updatedAt is Timestamp) stale[doc.id] = updatedAt;
            }
          }
          final mine = fixes[widget.uid];
          final partner = fixes.entries
              .where((entry) => entry.key != widget.uid)
              .map((entry) => entry.value)
              .firstOrNull;
          final distance = mine == null || partner == null
              ? null
              : approximateDistanceLabel(mine.distanceKmTo(partner));
          final oldest = fixes.values.isEmpty
              ? null
              : fixes.values
                    .map((fix) => fix.updatedAt)
                    .reduce((a, b) => a.isBefore(b) ? a : b);
          final staleLabel = stale.entries
              .map((entry) {
                final who = entry.key == widget.uid ? 'You' : 'Partner';
                return '$who last updated ${OurlyLocationFix(0, 0, updatedAt: entry.value.toDate()).ageLabel(now)}';
              })
              .join(' · ');
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .48,
                ),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_sharingStatus),
                        const SizedBox(height: 8),
                        Text(
                          snapshot.hasError
                              ? 'Unable to read locations. Check internet and location rules.'
                              : fixes.isEmpty
                              ? stale.isEmpty
                                    ? 'No fresh live locations. Each person chooses when to share.'
                                    : 'Live location unavailable. $staleLabel'
                              : '${fixes.length} fresh live location(s). $staleLabel',
                        ),
                        if (_mapError != null)
                          Text(
                            _mapError!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (distance != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            distance,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            OurlyLocationFix(
                              0,
                              0,
                              updatedAt: oldest!,
                            ).ageLabel(now),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: _pink),
                          onPressed: _sharingBusy ? null : _toggleSharing,
                          icon: Icon(
                            _activelySharing
                                ? Icons.location_off
                                : Icons.share_location,
                          ),
                          label: OurlyText(
                            _activelySharing
                                ? 'Stop Sharing'
                                : _sharingBusy
                                ? 'Checking permission…'
                                : _sharedSession?.state ==
                                          OurlyLocationSharingState
                                              .backgroundPermissionRequired ||
                                      _sharedSession?.state ==
                                          OurlyLocationSharingState
                                              .permissionBlocked
                                ? 'Open App Settings'
                                : 'Start Sharing',
                          ),
                        ),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            TextButton(
                              onPressed: () => _openSettings(app: true),
                              child: const OurlyText('App settings'),
                            ),
                            TextButton(
                              onPressed: () => _openSettings(),
                              child: const OurlyText('Location settings'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: OurlyHomeMapView(
                  uid: widget.uid,
                  coupleId: widget.coupleId,
                  partnerUid: partner == null
                      ? null
                      : fixes.entries
                            .firstWhere((entry) => entry.key != widget.uid)
                            .key,
                  pins: livePins,
                  liveLocations: true,
                  onMapError: (message) {
                    if (mounted && _mapError != message) {
                      setState(() => _mapError = message);
                    }
                  },
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
