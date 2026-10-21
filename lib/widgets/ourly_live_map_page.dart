import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ourly_location.dart';
import '../services/ourly_preferences.dart';

/// Foreground sharing is scoped to this route and requires a fresh opt-in.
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
  static const _pink = Color(0xFFF0558A);
  final _map = MapController();
  late final CollectionReference<Map<String, dynamic>> _locations;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream;
  StreamSubscription<Position>? _positions;
  StreamSubscription<ServiceStatus>? _services;
  StreamSubscription<User?>? _auth;
  Timer? _clock;
  Future<void> _writes = Future<void>.value();
  bool _sharing = false, _busy = false, _ready = false, _centered = false;
  bool _disposed = false;
  int _generation = 0;
  DateTime? _lastWrite;
  String _status = 'Your location is private. Tap Share my location to begin.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locations = FirebaseFirestore.instance
        .collection('couples')
        .doc(widget.coupleId)
        .collection('locations');
    _stream = _locations.snapshots();
    _auth = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user?.uid != widget.uid) unawaited(_stop());
    });
    // Rebuild to expire stale markers even without another Firestore event.
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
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
      if (permission == LocationPermission.deniedForever) {
        _message(
          'Location permission is blocked. Open app settings to allow it.',
        );
        return;
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        _message(
          'Location permission was declined. Your location stays private.',
        );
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
              accuracy: LocationAccuracy.high,
              distanceFilter: 0,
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
    if (_lastWrite != null && now.difference(_lastWrite!).inSeconds < 10)
      return;
    _lastWrite = now;
    // One write in flight. A stop is queued after any pending location write.
    _writes = _writes.then((_) async {
      if (!_current(generation) || !_sharing) return;
      try {
        await _locations.doc(widget.uid).set({
          'uid': widget.uid,
          'sharing': true,
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracy': position.accuracy,
          'capturedAt': Timestamp.fromDate(position.timestamp),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        if (_current(generation) && _sharing) {
          _message(
            'Sharing while this map is open. Updates about every 10 seconds.',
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

  Future<void> _stop({
    String message = 'Sharing stopped on this phone. Clearing your shared pin…',
  }) {
    final wasSharing = _sharing;
    ++_generation;
    _sharing = false;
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
          'uid': widget.uid,
          'sharing': false,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        _message('Sharing stopped. Your location is private.');
      } catch (_) {
        _message(
          'Sharing stopped on this phone. Remote marker expires within 90 seconds.',
        );
      }
    });
    return _writes;
  }

  bool _fresh(Map<String, dynamic> data) {
    return OurlyLocationFix.fromData(data, DateTime.now()) != null;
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

  void _fit(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    if (!_ready || docs.isEmpty) return;
    final points = docs
        .map(
          (d) => LatLng(
            (d.data()['latitude'] as num).toDouble(),
            (d.data()['longitude'] as num).toDouble(),
          ),
        )
        .toList();
    if (points.length == 1) {
      _map.move(points.first, 15);
    } else {
      _map.fitCamera(
        CameraFit.coordinates(
          coordinates: points,
          padding: const EdgeInsets.all(65),
          maxZoom: 16,
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    unawaited(_auth?.cancel());
    unawaited(_stop());
    _map.dispose();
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
          final docs = (snapshot.data?.docs ?? [])
              .where(
                (doc) =>
                    doc.data()['uid'] == doc.id &&
                    _fresh(doc.data()) &&
                    (doc.id != widget.uid || _sharing),
              )
              .toList();
          if (!_centered && _ready && docs.isNotEmpty) {
            _centered = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _fit(docs);
            });
          }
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
                        Text(_status),
                        const SizedBox(height: 8),
                        Text(
                          snapshot.hasError
                              ? 'Unable to read locations. Check internet and location rules.'
                              : docs.isEmpty
                              ? 'No current shared locations. Each person chooses when to share.'
                              : '${docs.length} current location(s). Pink: you. Purple: your partner.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: _pink),
                          onPressed: _sharing
                              ? () => unawaited(_stop())
                              : _busy
                              ? null
                              : () => unawaited(_start()),
                          icon: Icon(
                            _sharing
                                ? Icons.location_off
                                : Icons.share_location,
                          ),
                          label: OurlyText(
                            _sharing
                                ? 'Stop sharing'
                                : _busy
                                ? 'Checking permission…'
                                : 'Share my location',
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
                child: Stack(
                  children: [
                    FlutterMap(
                      mapController: _map,
                      options: MapOptions(
                        initialCenter: const LatLng(12.8797, 121.7740),
                        initialZoom: 5,
                        onMapReady: () {
                          if (mounted) setState(() => _ready = true);
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.example.our_app',
                        ),
                        MarkerLayer(
                          markers: docs.map((doc) {
                            final data = doc.data();
                            final mine = doc.id == widget.uid;
                            return Marker(
                              point: LatLng(
                                (data['latitude'] as num).toDouble(),
                                (data['longitude'] as num).toDouble(),
                              ),
                              width: 100,
                              height: 66,
                              child: Semantics(
                                label: mine
                                    ? 'Your location'
                                    : 'Partner location',
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.location_on,
                                      size: 38,
                                      color: mine
                                          ? _pink
                                          : const Color(0xFF8A7CF0),
                                    ),
                                    Container(
                                      color: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                      ),
                                      child: Text(
                                        mine ? 'You' : 'Partner',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        RichAttributionWidget(
                          attributions: [
                            TextSourceAttribution(
                              'OpenStreetMap contributors',
                              onTap: () {
                                unawaited(
                                  launchUrl(
                                    Uri.parse(
                                      'https://www.openstreetmap.org/copyright',
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                    Positioned(
                      right: 12,
                      top: 12,
                      child: FloatingActionButton.small(
                        heroTag: 'ourly-map-fit',
                        tooltip: 'Show both locations',
                        onPressed: docs.isEmpty ? null : () => _fit(docs),
                        child: const Icon(Icons.center_focus_strong),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
