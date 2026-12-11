import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ourly_home_locations.dart';
import 'ourly_avatar.dart';
import 'ourly_home_map_view.dart';

class OurlyHomeMapPage extends StatefulWidget {
  const OurlyHomeMapPage({
    super.key,
    required this.uid,
    required this.coupleId,
    this.partnerUid,
  });
  final String uid, coupleId;
  final String? partnerUid;
  @override
  State<OurlyHomeMapPage> createState() => _OurlyHomeMapPageState();
}

class _OurlyHomeMapPageState extends State<OurlyHomeMapPage> {
  final _locations = OurlyHomeLocations();
  MapboxMap? _map;
  Map<String, OurlyHomePin> _pins = const {};
  bool _selecting = false, _satellite = false, _swapped = false;
  bool _locating = false, _saving = false;
  Position? _selectedPosition;
  String? _mapError, _geofenceConfigKey;

  void _onMapCreated(MapboxMap map) {
    _map = map;
  }

  void _beginSelection() {
    setState(() {
      _selecting = true;
      _selectedPosition = null;
    });
  }

  Future<void> _confirmPin(Position position) async {
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share this home pin?'),
        content: const Text(
          'This location will be shared with your paired partner as your home.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Share pin'),
          ),
        ],
      ),
    );
    if (save != true || !mounted || _saving) return;
    setState(() => _saving = true);
    try {
      await _locations.save(
        coupleId: widget.coupleId,
        uid: widget.uid,
        latitude: position.lat.toDouble(),
        longitude: position.lng.toDouble(),
        shared: true,
        departureAlertsEnabled:
            _pins[widget.uid]?.departureAlertsEnabled ?? false,
      );
      if (mounted)
        setState(() {
          _selecting = false;
          _selectedPosition = null;
        });
    } catch (error) {
      if (mounted)
        _message(
          error.toString().contains('permission-denied')
              ? 'You do not have permission to save this home pin.'
              : 'Your home pin could not be saved.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      if (!await geo.Geolocator.isLocationServiceEnabled()) {
        throw StateError('Turn on device location and try again.');
      }
      var permission = await geo.Geolocator.checkPermission();
      if (permission == geo.LocationPermission.denied) {
        permission = await geo.Geolocator.requestPermission();
      }
      if (permission == geo.LocationPermission.deniedForever) {
        throw StateError('Location permission is blocked in Android settings.');
      }
      if (permission == geo.LocationPermission.denied ||
          permission == geo.LocationPermission.unableToDetermine) {
        throw StateError('Location permission was not granted.');
      }
      final current = await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
        ),
      );
      final selected = Position(current.longitude, current.latitude);
      await _map?.easeTo(
        CameraOptions(center: Point(coordinates: selected), zoom: 15),
        MapAnimationOptions(duration: 700),
      );
      if (mounted)
        setState(() {
          _selecting = true;
          _selectedPosition = selected;
        });
    } catch (error) {
      if (mounted) _message('$error'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _centerHomes() async {
    final map = _map;
    final pins = <OurlyHomePin>[
      ?_pins[widget.uid],
      if (widget.partnerUid case final partnerUid?)
        ?_pins[partnerUid],
    ];
    if (map == null || pins.isEmpty) return;
    final minLat = pins.map((pin) => pin.latitude).reduce(math.min);
    final maxLat = pins.map((pin) => pin.latitude).reduce(math.max);
    final minLng = pins.map((pin) => pin.longitude).reduce(math.min);
    final maxLng = pins.map((pin) => pin.longitude).reduce(math.max);
    final span = math.max(maxLat - minLat, maxLng - minLng).clamp(.0001, 180);
    final zoom = (8.2 - math.log(span) / math.ln2).clamp(2.5, 15.0);
    await map.easeTo(
      CameraOptions(
        center: Point(
          coordinates: Position((minLng + maxLng) / 2, (minLat + maxLat) / 2),
        ),
        zoom: pins.length == 1 ? 13 : zoom.toDouble(),
      ),
      MapAnimationOptions(duration: 650),
    );
  }

  Future<void> _removePin() async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove your home pin?'),
        content: const Text(
          'Your partner will no longer see this home location.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove != true) return;
    try {
      await OurlyHomeLocations.disableGeofence();
      await _locations.remove(coupleId: widget.coupleId, uid: widget.uid);
    } catch (_) {
      if (mounted) _message('Your home pin could not be removed.');
    }
  }

  Future<void> _directions() async {
    final destination = widget.partnerUid == null
        ? null
        : _pins[widget.partnerUid!];
    if (destination == null)
      return _message('Set both home pins before opening directions.');
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${destination.latitude},${destination.longitude}',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted)
      _message('No supported directions app is available.');
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _syncGeofence(OurlyHomePin? mine) {
    if (mine == null || !mine.departureAlertsEnabled) {
      if (_geofenceConfigKey != null) {
        _geofenceConfigKey = null;
        unawaited(OurlyHomeLocations.disableGeofence());
      }
      return;
    }
    final key = '${mine.latitude}:${mine.longitude}';
    if (key == _geofenceConfigKey) return;
    _geofenceConfigKey = key;
    unawaited(
      OurlyHomeLocations.configureGeofence(
        coupleId: widget.coupleId,
        uid: widget.uid,
        latitude: mine.latitude,
        longitude: mine.longitude,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Home Distance'),
      actions: [
        IconButton(
          tooltip: _satellite ? 'Street map' : 'Satellite map',
          icon: Icon(
            _satellite ? Icons.map_outlined : Icons.satellite_alt_outlined,
          ),
          onPressed: () => setState(() => _satellite = !_satellite),
        ),
        IconButton(
          tooltip: 'Center homes',
          icon: const Icon(Icons.center_focus_strong),
          onPressed: _centerHomes,
        ),
      ],
    ),
    body: StreamBuilder<Map<String, OurlyHomePin>>(
      stream: _locations.watch(widget.coupleId),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          _pins = snapshot.data!;
          _syncGeofence(_pins[widget.uid]);
        }
        final mine = _pins[widget.uid];
        final candidatePartner = widget.partnerUid == null
            ? null
            : _pins[widget.partnerUid!];
        final partner = candidatePartner?.shared == true
            ? candidatePartner
            : null;
        final visiblePins = <String, OurlyHomePin>{};
        if (mine != null) visiblePins[widget.uid] = mine;
        if (partner != null) visiblePins[widget.partnerUid!] = partner;
        final distance = mine == null || partner == null
            ? null
            : OurlyHomeLocations.distanceKm(mine, partner);
        final displayUid = _swapped && widget.partnerUid != null
            ? widget.partnerUid!
            : widget.uid;
        final displayPartner = _swapped ? widget.uid : widget.partnerUid;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            SizedBox(
              height: 480,
              child: OurlyHomeMapView(
                uid: displayUid,
                coupleId: widget.coupleId,
                partnerUid: displayPartner,
                pins: visiblePins,
                satellite: _satellite,
                onMapCreated: _onMapCreated,
                onMapError: (error) => setState(() => _mapError = error),
                selecting: _selecting,
                onSelectionChanged: (position) =>
                    setState(() => _selectedPosition = position),
              ),
            ),
            if (_mapError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_mapError!, textAlign: TextAlign.center),
              ),
            const SizedBox(height: 14),
            if (_selecting) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _selectedPosition == null
                            ? 'Move the map to choose a location'
                            : '${_selectedPosition!.lat.toStringAsFixed(6)}, ${_selectedPosition!.lng.toStringAsFixed(6)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _locating ? null : _useMyLocation,
                              icon: _locating
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.my_location),
                              label: const Text('Use My Location'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _selectedPosition == null || _saving
                                  ? null
                                  : () => _confirmPin(_selectedPosition!),
                              icon: _saving
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.check),
                              label: const Text('Confirm Location'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Distance Between Us',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      distance == null
                          ? 'Set both home pins to calculate distance'
                          : '${distance.toStringAsFixed(1)} km',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    const SizedBox(height: 6),
                    const Text('Distance just makes our story more special. ❤'),
                  ],
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  _HomeRow(
                    uid: widget.uid,
                    coupleId: widget.coupleId,
                    title: 'Your Home',
                    pin: mine,
                    editable: true,
                    onEdit: _beginSelection,
                  ),
                  const Divider(height: 1),
                  _HomeRow(
                    uid: widget.partnerUid,
                    coupleId: widget.coupleId,
                    title: "Partner's Home",
                    pin: partner,
                    editable: false,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: distance == null ? null : _directions,
                    icon: const Icon(Icons.navigation_outlined),
                    label: const Text('Get Directions'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: distance == null
                        ? null
                        : () => setState(() => _swapped = !_swapped),
                    icon: const Icon(Icons.swap_horiz),
                    label: Text(
                      _swapped ? 'Your Perspective' : 'Swap Locations',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _map == null || _saving
                        ? null
                        : _beginSelection,
                    icon: const Icon(Icons.location_on),
                    label: Text(
                      _selecting
                          ? 'Move map to update pin'
                          : mine == null
                          ? 'Set Your Home'
                          : 'Edit Your Home',
                    ),
                  ),
                ),
                if (mine != null) ...[
                  const SizedBox(width: 10),
                  IconButton.filledTonal(
                    tooltip: 'Remove your home pin',
                    onPressed: _removePin,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    ),
  );
}

class _HomeRow extends StatelessWidget {
  const _HomeRow({
    required this.uid,
    required this.coupleId,
    required this.title,
    required this.pin,
    required this.editable,
    this.onEdit,
  });
  final String? uid;
  final String coupleId, title;
  final OurlyHomePin? pin;
  final bool editable;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: uid == null
        ? const CircleAvatar(child: Icon(Icons.person_outline))
        : OurlyAvatar(uid: uid!, coupleId: coupleId, radius: 21),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Text(
      pin == null
          ? 'Not set'
          : '${pin!.latitude.toStringAsFixed(5)}, ${pin!.longitude.toStringAsFixed(5)}',
    ),
    trailing: editable
        ? IconButton(
            tooltip: 'Edit your home',
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
          )
        : const Icon(Icons.lock_outline, size: 18),
  );
}
