import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:our_app/services/ourly_home_locations.dart';
import 'package:our_app/services/ourly_location.dart';

void main() {
  test('calculates home-to-home distance in kilometers', () {
    const manila = OurlyHomePin(
      uid: 'a',
      latitude: 14.5995,
      longitude: 120.9842,
      shared: true,
    );
    const quezonCity = OurlyHomePin(
      uid: 'b',
      latitude: 14.6760,
      longitude: 121.0437,
      shared: true,
    );

    final distance = OurlyHomeLocations.distanceKm(manila, quezonCity);

    expect(distance, greaterThan(9));
    expect(distance, lessThan(12));
  });

  test('accepts fresh opted-in fixes and rejects stopped or stale fixes', () {
    final now = DateTime(2026, 10, 31, 10);
    Map<String, dynamic> data(DateTime updatedAt) => {
      'sharingEnabled': true,
      'latitude': 14.5995,
      'longitude': 120.9842,
      'accuracyMeters': 12.5,
      'capturedAt': Timestamp.fromDate(updatedAt),
      'updatedAt': Timestamp.fromDate(updatedAt),
    };
    final fresh = OurlyLocationFix.fromData(data(now), now);
    expect(fresh?.accuracyMeters, 12.5);
    expect(
      OurlyLocationFix.fromData(
        data(now.subtract(const Duration(minutes: 7))),
        now,
      ),
      isNull,
    );
    expect(
      OurlyLocationFix.fromData({...data(now), 'sharingEnabled': false}, now),
      isNull,
    );
  });

  test('distance is available only from both fresh paired locations', () {
    final now = DateTime(2026, 10, 31, 10);
    Map<String, dynamic> fix(double longitude) => {
      'sharingEnabled': true,
      'latitude': 14.5995,
      'longitude': longitude,
      'accuracyMeters': 8.0,
      'capturedAt': Timestamp.fromDate(now),
      'updatedAt': Timestamp.fromDate(now),
    };
    final status = OurlyHomeDistanceStatus.fromLocations(
      locations: {'me': fix(120.9842), 'partner': fix(121.0842)},
      uid: 'me',
      partnerUid: 'partner',
      now: now,
    );
    expect(status.available, isTrue);
    expect(status.message, contains('apart'));
  });
}
