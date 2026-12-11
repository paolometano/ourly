import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;

import '../services/ourly_home_locations.dart';
import 'ourly_avatar.dart';

class OurlyHomeMapView extends StatefulWidget {
  const OurlyHomeMapView({
    super.key,
    required this.uid,
    required this.coupleId,
    required this.pins,
    this.partnerUid,
    this.compact = false,
    this.satellite = false,
    this.onMapCreated,
    this.onMapError,
    this.selecting = false,
    this.onSelectionChanged,
    this.liveLocations = false,
  });

  final String uid, coupleId;
  final String? partnerUid;
  final Map<String, OurlyHomePin> pins;
  final bool compact, satellite;
  final ValueChanged<MapboxMap>? onMapCreated;
  final ValueChanged<String>? onMapError;
  final bool selecting;
  final bool liveLocations;
  final ValueChanged<Position>? onSelectionChanged;

  static const accessToken = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

  @override
  State<OurlyHomeMapView> createState() => _OurlyHomeMapViewState();
}

class _OurlyHomeMapViewState extends State<OurlyHomeMapView> {
  MapboxMap? _map;
  CircleAnnotationManager? _pinAnnotations;
  Map<String, Offset> _markerPositions = const {};
  int _projectionGeneration = 0;

  @override
  void didUpdateWidget(covariant OurlyHomeMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pinsChanged = !_samePins(oldWidget.pins, widget.pins);
    if (pinsChanged ||
        oldWidget.uid != widget.uid ||
        oldWidget.partnerUid != widget.partnerUid) {
      unawaited(_syncPinAnnotations());
      unawaited(_projectMarkers());
      if (!widget.selecting &&
          (!widget.liveLocations ||
              oldWidget.pins.length != widget.pins.length)) {
        unawaited(_fitPins());
      }
    }
  }

  bool _samePins(
    Map<String, OurlyHomePin> first,
    Map<String, OurlyHomePin> second,
  ) {
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      final other = second[entry.key];
      final pin = entry.value;
      if (other == null ||
          pin.latitude != other.latitude ||
          pin.longitude != other.longitude ||
          pin.updatedAt != other.updatedAt) {
        return false;
      }
    }
    return true;
  }

  Future<void> _syncPinAnnotations() async {
    final manager = _pinAnnotations;
    if (manager == null) return;
    await manager.deleteAll();
    final pins = _visiblePins;
    if (pins.isEmpty) return;
    await manager.createMulti([
      for (final pin in pins)
        CircleAnnotationOptions(
          geometry: Point(coordinates: Position(pin.longitude, pin.latitude)),
          circleColor: const Color(0xFFE42D6B).toARGB32(),
          circleRadius: widget.compact ? 7 : 9,
          circleStrokeColor: Colors.white.toARGB32(),
          circleStrokeWidth: 3,
        ),
    ]);
  }

  Future<void> _projectMarkers() async {
    final map = _map;
    if (map == null) return;
    final generation = ++_projectionGeneration;
    final positions = <String, Offset>{};
    for (final entry in widget.pins.entries) {
      if (entry.key != widget.uid && entry.key != widget.partnerUid) continue;
      final pin = entry.value;
      final pixel = await map.pixelForCoordinate(
        Point(coordinates: Position(pin.longitude, pin.latitude)),
      );
      positions[entry.key] = Offset(pixel.x, pixel.y);
    }
    if (!mounted || generation != _projectionGeneration) return;
    setState(() => _markerPositions = positions);
  }

  Future<void> _selectAtPin(Size size) async {
    final map = _map;
    if (map == null || !widget.selecting) return;
    final point = await map.coordinateForPixel(
      ScreenCoordinate(x: size.width / 2, y: size.height / 2),
    );
    if (mounted) widget.onSelectionChanged?.call(point.coordinates);
  }

  Future<void> _fitPins() async {
    final map = _map;
    final pins = _visiblePins;
    if (map == null || pins.isEmpty) return;
    final minLat = pins.map((p) => p.latitude).reduce(math.min);
    final maxLat = pins.map((p) => p.latitude).reduce(math.max);
    final minLng = pins.map((p) => p.longitude).reduce(math.min);
    final maxLng = pins.map((p) => p.longitude).reduce(math.max);
    final span = math.max(maxLat - minLat, maxLng - minLng).clamp(.0001, 180);
    final zoom = (8.2 - math.log(span) / math.ln2).clamp(2.5, 15.0);
    await map.easeTo(
      CameraOptions(
        center: Point(
          coordinates: Position((minLng + maxLng) / 2, (minLat + maxLat) / 2),
        ),
        zoom: pins.length == 1 ? 13 : zoom.toDouble(),
        padding: MbxEdgeInsets(
          top: widget.compact ? 45 : 75,
          left: 55,
          bottom: widget.compact ? 45 : 75,
          right: 55,
        ),
      ),
      MapAnimationOptions(duration: 650),
    );
  }

  List<OurlyHomePin> get _visiblePins {
    final visible = <OurlyHomePin>[];
    final mine = widget.pins[widget.uid];
    if (mine != null) visible.add(mine);
    final partnerUid = widget.partnerUid;
    if (partnerUid != null) {
      final partner = widget.pins[partnerUid];
      if (partner != null) visible.add(partner);
    }
    return visible;
  }

  @override
  Widget build(BuildContext context) {
    if (OurlyHomeMapView.accessToken.trim().isEmpty) {
      return const _MapMessage(
        icon: Icons.map_outlined,
        text: 'Map preview unavailable in this build',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => ClipRRect(
        borderRadius: BorderRadius.circular(widget.compact ? 18 : 24),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: widget.compact,
              child: MapWidget(
                key: ValueKey('ourly-home-map-${widget.compact}'),
                gestureRecognizers: widget.compact
                    ? const <Factory<OneSequenceGestureRecognizer>>{}
                    : <Factory<OneSequenceGestureRecognizer>>{
                        Factory<EagerGestureRecognizer>(
                          EagerGestureRecognizer.new,
                        ),
                      },
                styleUri: widget.satellite
                    ? MapboxStyles.SATELLITE_STREETS
                    : MapboxStyles.STANDARD,
                onMapCreated: (map) {
                  _map = map;
                  unawaited(
                    map.annotations.createCircleAnnotationManager().then<void>((
                      manager,
                    ) async {
                      if (mounted && _map == map) {
                        _pinAnnotations = manager;
                        await _syncPinAnnotations();
                      }
                    }),
                  );
                  unawaited(
                    map.gestures.updateSettings(
                      GesturesSettings(
                        scrollEnabled: true,
                        pinchToZoomEnabled: true,
                        doubleTapToZoomInEnabled: true,
                        quickZoomEnabled: true,
                      ),
                    ),
                  );
                  widget.onMapCreated?.call(map);
                  unawaited(_fitPins());
                },
                onCameraChangeListener: (_) => unawaited(_projectMarkers()),
                onStyleLoadedListener: (_) => unawaited(_syncPinAnnotations()),
                onMapIdleListener: (_) async {
                  await _projectMarkers();
                  await _selectAtPin(constraints.biggest);
                },
                onMapLoadErrorListener: (error) {
                  widget.onMapError?.call('Map could not be loaded.');
                },
              ),
            ),
            IgnorePointer(
              child: _HomeMapOverlay(
                uid: widget.uid,
                coupleId: widget.coupleId,
                partnerUid: widget.partnerUid,
                pins: widget.pins,
                positions: _markerPositions,
                compact: widget.compact,
                liveLocations: widget.liveLocations,
              ),
            ),
            if (widget.selecting)
              IgnorePointer(
                child: Stack(
                  children: [
                    Positioned(
                      left: constraints.maxWidth / 2 - 24,
                      top: constraints.maxHeight / 2 - 48,
                      child: const Icon(
                        Icons.location_pin,
                        color: Color(0xFFE42D6B),
                        size: 48,
                        shadows: [Shadow(color: Colors.white, blurRadius: 5)],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HomeMapOverlay extends StatelessWidget {
  const _HomeMapOverlay({
    required this.uid,
    required this.coupleId,
    required this.partnerUid,
    required this.pins,
    required this.positions,
    required this.compact,
    required this.liveLocations,
  });

  final String uid, coupleId;
  final String? partnerUid;
  final Map<String, OurlyHomePin> pins;
  final Map<String, Offset> positions;
  final bool compact;
  final bool liveLocations;

  @override
  Widget build(BuildContext context) {
    final mine = pins[uid];
    final partner = partnerUid == null ? null : pins[partnerUid!];
    if (mine == null && partner == null) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, size) {
        final minePoint = positions[uid];
        final partnerPoint = partnerUid == null ? null : positions[partnerUid!];
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (minePoint != null && partnerPoint != null)
              CustomPaint(
                size: size.biggest,
                painter: _ConnectionPainter(minePoint, partnerPoint),
              ),
            if (mine != null && minePoint != null)
              _AvatarMarker(
                point: minePoint,
                uid: uid,
                coupleId: coupleId,
                label: liveLocations ? 'You' : 'Your Home',
                compact: compact,
              ),
            if (partner != null && partnerPoint != null)
              _AvatarMarker(
                point: partnerPoint,
                uid: partnerUid!,
                coupleId: coupleId,
                label: liveLocations ? 'Partner' : "Partner's Home",
                compact: compact,
              ),
          ],
        );
      },
    );
  }
}

class _AvatarMarker extends StatelessWidget {
  const _AvatarMarker({
    required this.point,
    required this.uid,
    required this.coupleId,
    required this.label,
    required this.compact,
  });
  final Offset point;
  final String uid, coupleId, label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final radius = compact ? 18.0 : 24.0;
    return Positioned(
      left: point.dx - radius,
      top: point.dy - radius,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 7,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: OurlyAvatar(
              uid: uid,
              coupleId: coupleId,
              radius: radius - 3,
            ),
          ),
          if (!compact)
            Container(
              margin: const EdgeInsets.only(top: 3),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(color: Colors.black12, blurRadius: 4),
                ],
              ),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ConnectionPainter extends CustomPainter {
  const _ConnectionPainter(this.start, this.end);
  final Offset start, end;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFE42D6B)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final length = (end - start).distance;
    for (double value = 0; value < length; value += 12) {
      canvas.drawLine(
        Offset.lerp(start, end, value / length)!,
        Offset.lerp(start, end, math.min(value + 6, length) / length)!,
        paint,
      );
    }
    final midpoint = Offset.lerp(start, end, .5)!;
    final heart = TextPainter(
      text: const TextSpan(
        text: '♥',
        style: TextStyle(
          color: Color(0xFFE42D6B),
          fontSize: 28,
          shadows: [Shadow(color: Colors.white, blurRadius: 3)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    heart.paint(canvas, midpoint - Offset(heart.width / 2, heart.height / 2));
  }

  @override
  bool shouldRepaint(covariant _ConnectionPainter oldDelegate) =>
      oldDelegate.start != start || oldDelegate.end != end;
}

class _MapMessage extends StatelessWidget {
  const _MapMessage({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.primaryContainer
        .withValues(alpha: .45),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}
