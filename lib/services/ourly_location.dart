import 'package:cloud_firestore/cloud_firestore.dart';

class OurlyLocationFix {
  const OurlyLocationFix(this.latitude, this.longitude);
  final double latitude, longitude;

  static OurlyLocationFix? fromData(Map<String, dynamic> data, DateTime now) {
    final updated = data['updatedAt'];
    final captured = data['capturedAt'];
    final latitude = data['latitude'];
    final longitude = data['longitude'];
    if (data['sharing'] != true ||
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
        updateAge >= const Duration(seconds: 90) ||
        captureAge < const Duration(seconds: -30) ||
        captureAge >= const Duration(seconds: 90))
      return null;
    return OurlyLocationFix(latitude.toDouble(), longitude.toDouble());
  }
}
