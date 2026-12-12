import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart' as geo;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox hide LocationSettings;

import '../services/ourly_home_locations.dart';
import '../services/ourly_location.dart';
import '../services/ourly_notifications.dart';
import '../services/ourly_preferences.dart';
import '../services/ourly_relationship.dart';
import '../services/ourly_unread_badges.dart';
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
  late final CollectionReference<Map<String, dynamic>> _locations;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream;
  StreamSubscription<geo.Position>? _positions;
  StreamSubscription<geo.ServiceStatus>? _services;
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
  mapbox.MapboxMap? _map;
  bool _satellite = false;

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

  Future<void> __start() async {
    if (_busy || _sharing) return;
    final generation = ++_generation;
    setState(() => _busy = true);
    try {
      if (!await geo.Geolocator.isLocationServiceEnabled()) {
        _message('Turn on your phone location, then tap Share my location.');
        return;
      }
      var permission = await geo.Geolocator.checkPermission();
      if (permission == geo.LocationPermission.denied) {
        permission = await geo.Geolocator.requestPermission();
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
        _services = geo.Geolocator.getServiceStatusStream().listen((status) {
          if (status == geo.ServiceStatus.disabled) {
            unawaited(
              _stop(message: 'Sharing stopped because phone location is off.'),
            );
          }
        });
      _positions =
          geo.Geolocator.getPositionStream(
            locationSettings: geo.LocationSettings(
              accuracy: geo.LocationAccuracy.medium,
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

  void _publish(geo.Position position, int generation) {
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
      final position = await geo.Geolocator.getCurrentPosition(
        locationSettings: geo.LocationSettings(
          accuracy: geo.LocationAccuracy.medium,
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

  Future<void> __openSettings({bool app = false}) async {
    try {
      final opened = app
          ? await geo.Geolocator.openAppSettings()
          : await geo.Geolocator.openLocationSettings();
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
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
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
        final partnerUid = fixes.keys
            .where((key) => key != widget.uid)
            .firstOrNull;
        final _ = partnerUid != null ? fixes[partnerUid] : null;

        // --- Days Together ---
        QueryDocumentSnapshot<Map<String, dynamic>>? metaDoc;
        for (final doc in snapshot.data?.docs ?? []) {
          if (doc.id == 'meta') {
            metaDoc = doc;
            break;
          }
        }
        final daysTogether = OurlyRelationship.daysTogether(
          OurlyRelationship.startDay(metaDoc?.data() ?? {}) ?? now,
        );

        // --- Unread notification badge ---
        return ValueListenableBuilder<OurlyUnreadCounts>(
          valueListenable: OurlyUnreadBadges.instance.counts,
          builder: (_, unread, __) => Stack(
            children: [
              // Full-bleed map
              OurlyHomeMapView(
                uid: widget.uid,
                coupleId: widget.coupleId,
                partnerUid: partnerUid,
                pins: livePins,
                liveLocations: true,
                satellite: _satellite,
                onMapCreated: (map) => _map = map,
                onMapError: (message) {
                  if (mounted && _mapError != message) {
                    setState(() => _mapError = message);
                  }
                },
              ),

              // Safe area insets for status bar
              SafeArea(
                child: Column(
                  children: [
                    // Top row: Together pill (left), Search (left-middle), Notifications bell (right)
                    _TopBar(
                      daysTogether: daysTogether,
                      onSearch: () {
                        // TODO: navigate to search
                      },
                      onNotifications: () {
                        Navigator.pop(context);
                        // The shell's _onNotificationTab handles this
                        OurlyNotifications.instance.selectedTab.value = 1;
                      },
                      unreadCount: unread.chat + unread.plans + unread.notes + unread.memories,
                    ),
                    const Spacer(),
                    // Bottom tab bar (panda + 4 tabs)
                    _BottomTabBar(
                      currentTab: 0, // Live Map is its own screen, but we show the tab bar for consistency
                      onTabSelected: (index) {
                        Navigator.pop(context, index);
                      },
                    ),
                  ],
                ),
              ),

              // Right side floating buttons: GPS, Compass, Layers
              Positioned(
                right: 12,
                top: MediaQuery.of(context).padding.top + 60,
                child: _RightButtonColumn(
                  onGpsTap: () => _centerOnUser(mine),
                  onCompassTap: _resetBearing,
                  onLayersTap: _showLayerOptions,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _centerOnUser(OurlyLocationFix? mine) {
    final map = _map;
    if (map == null || mine == null) return;
    map.setCamera(
      mapbox.CameraOptions(
        center: mapbox.Point(
          coordinates: mapbox.Position(mine.longitude, mine.latitude),
        ),
        zoom: 15,
      ),
    );
  }

  void _resetBearing() {
    final map = _map;
    if (map == null) return;
    map.setCamera(mapbox.CameraOptions(bearing: 0));
  }

  void _showLayerOptions() {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.map_rounded),
              title: const Text('Standard'),
              onTap: () {
                setState(() => _satellite = false);
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.satellite_rounded),
              title: const Text('Satellite'),
              onTap: () {
                setState(() => _satellite = true);
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.terrain_rounded),
              title: const Text('Terrain'),
              onTap: () {
                setState(() => _satellite = true); // Terrain uses satellite in Mapbox
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Top bar with Together pill, Search, and Notifications bell.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.daysTogether,
    required this.onSearch,
    required this.onNotifications,
    required this.unreadCount,
  });

  final int daysTogether;
  final VoidCallback onSearch;
  final VoidCallback onNotifications;
  final int unreadCount;

  @override
  Widget build(BuildContext context) {
    final pink = OurlyPreferences.instance.chatAccentColor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          // Together pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: pink,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: pink.withValues(alpha: .3),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Text(
              'Together for $daysTogether days',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const Spacer(),
          // Search button
          Material(
            color: Colors.white,
            shape: const CircleBorder(),
            elevation: 2,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onSearch,
              child: const Padding(
                padding: EdgeInsets.all(10),
                child: Icon(Icons.search_rounded, size: 22),
              ),
            ),
          ),
          const SizedBox(width: 10),
          // Notifications bell with badge
          Stack(
            children: [
              Material(
                color: Colors.white,
                shape: const CircleBorder(),
                elevation: 2,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onNotifications,
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(Icons.notifications_none_rounded, size: 22),
                  ),
                ),
              ),
              if (unreadCount > 0)
                Positioned(
                  right: 2,
                  top: 2,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                    decoration: BoxDecoration(
                      color: pink,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      unreadCount > 99 ? '99+' : '$unreadCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Bottom tab bar with 4 tabs and center panda icon.
class _BottomTabBar extends StatelessWidget {
  const _BottomTabBar({
    required this.currentTab,
    required this.onTabSelected,
  });

  final int currentTab;
  final ValueChanged<int> onTabSelected;

  static const _labels = ['Live Map', 'Chat', 'Plans', 'Notes', 'Memories'];
  static const _icons = [
    Icons.map_rounded,
    Icons.chat_bubble_rounded,
    Icons.calendar_month_rounded,
    Icons.sticky_note_2_rounded,
    Icons.photo_library_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    final pink = OurlyPreferences.instance.chatAccentColor;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .15),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: List.generate(5, (i) {
          final isCenter = i == 2; // Center is index 2 (panda)
          if (isCenter) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTabSelected(0), // Panda goes to Live Map
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: pink,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: pink.withValues(alpha: .4),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.pets_rounded, color: Colors.white, size: 24),
              ),
            );
          }
          final adjustedIndex = i > 2 ? i - 1 : i; // Skip center for tab index
          final on = adjustedIndex == currentTab;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTabSelected(adjustedIndex),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _icons[adjustedIndex],
                    size: 24,
                    color: on ? pink : const Color(0xFF9B8F99),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _labels[adjustedIndex],
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                      color: on ? pink : const Color(0xFF9B8F99),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Right side floating button column: GPS, Compass, Layers.
class _RightButtonColumn extends StatelessWidget {
  const _RightButtonColumn({
    required this.onGpsTap,
    required this.onCompassTap,
    required this.onLayersTap,
  });

  final VoidCallback onGpsTap;
  final VoidCallback onCompassTap;
  final VoidCallback onLayersTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FloatingButton(icon: Icons.my_location_rounded, onTap: onGpsTap),
        const SizedBox(height: 8),
        _FloatingButton(icon: Icons.explore_rounded, onTap: onCompassTap),
        const SizedBox(height: 8),
        _FloatingButton(icon: Icons.layers_rounded, onTap: onLayersTap),
      ],
    );
  }
}

class _FloatingButton extends StatelessWidget {
  const _FloatingButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, size: 22),
        ),
      ),
    );
  }
}
