import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';

class OurlyHomePin {
  const OurlyHomePin({
    required this.uid,
    required this.latitude,
    required this.longitude,
    required this.shared,
    this.departureAlertsEnabled = false,
    this.updatedAt,
  });

  final String uid;
  final double latitude;
  final double longitude;
  final bool shared;
  final bool departureAlertsEnabled;
  final DateTime? updatedAt;

  factory OurlyHomePin.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data() ?? const <String, dynamic>{};
    return OurlyHomePin(
      uid: (data['uid'] as String?) ?? snapshot.id,
      latitude: (data['latitude'] as num).toDouble(),
      longitude: (data['longitude'] as num).toDouble(),
      shared: data['shared'] == true,
      departureAlertsEnabled: data['departureAlertsEnabled'] == true,
      updatedAt: (data['updatedAt'] as Timestamp?)?.toDate(),
    );
  }
}

class OurlyHomeLocations {
  OurlyHomeLocations({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _pins(String coupleId) =>
      _firestore.collection('couples').doc(coupleId).collection('homePins');

  Stream<Map<String, OurlyHomePin>> watch(String coupleId) =>
      _pins(coupleId).snapshots().map(
        (snapshot) => {
          for (final document in snapshot.docs)
            document.id: OurlyHomePin.fromSnapshot(document),
        },
      );

  Future<void> save({
    required String coupleId,
    required String uid,
    required double latitude,
    required double longitude,
    required bool shared,
    bool departureAlertsEnabled = false,
  }) => _pins(coupleId).doc(uid).set({
    'uid': uid,
    'latitude': latitude,
    'longitude': longitude,
    'shared': shared,
    'departureAlertsEnabled': departureAlertsEnabled,
    'updatedAt': FieldValue.serverTimestamp(),
  });

  Future<void> remove({required String coupleId, required String uid}) =>
      _pins(coupleId).doc(uid).delete();

  Future<void> setDepartureAlerts({
    required String coupleId,
    required String uid,
    required bool enabled,
  }) => _pins(coupleId).doc(uid).update({
    'departureAlertsEnabled': enabled,
    'updatedAt': FieldValue.serverTimestamp(),
  });

  static const _geofenceChannel = MethodChannel('ourly/home_geofence');

  static Future<void> configureGeofence({
    required String coupleId,
    required String uid,
    required double latitude,
    required double longitude,
    double radiusMeters = 200,
  }) => _geofenceChannel.invokeMethod('configure', {
    'coupleId': coupleId,
    'uid': uid,
    'latitude': latitude,
    'longitude': longitude,
    'radiusMeters': radiusMeters,
  });

  static Future<void> disableGeofence() =>
      _geofenceChannel.invokeMethod('disable');

  static double distanceKm(OurlyHomePin first, OurlyHomePin second) {
    const earthRadiusKm = 6371.0088;
    final lat1 = first.latitude * math.pi / 180;
    final lat2 = second.latitude * math.pi / 180;
    final deltaLat = (second.latitude - first.latitude) * math.pi / 180;
    final deltaLng = (second.longitude - first.longitude) * math.pi / 180;
    final haversine =
        math.pow(math.sin(deltaLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(deltaLng / 2), 2);
    return earthRadiusKm *
        2 *
        math.atan2(math.sqrt(haversine), math.sqrt(1 - haversine));
  }
}
