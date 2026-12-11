import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_home_locations.dart';
import 'package:our_app/widgets/ourly_home_distance.dart';

const _mine = OurlyHomePin(
  uid: 'mine',
  latitude: 14.5995,
  longitude: 120.9842,
  shared: true,
);
const _partner = OurlyHomePin(
  uid: 'partner',
  latitude: 14.6760,
  longitude: 121.0437,
  shared: true,
);

Widget _app(Stream<Map<String, OurlyHomePin>> stream, {VoidCallback? onTap}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: OurlyHomeLocationsCard(
            uid: 'mine',
            coupleId: 'couple',
            partnerUid: 'partner',
            pinStream: stream,
            avatarBuilder: (uid, coupleId, radius) =>
                CircleAvatar(radius: radius),
            onTap: onTap ?? () {},
          ),
        ),
      ),
    );

void main() {
  testWidgets('shows loading, no-pin, and Firestore error states', (
    tester,
  ) async {
    final pins = StreamController<Map<String, OurlyHomePin>>();
    addTearDown(pins.close);
    await tester.pumpWidget(_app(pins.stream));

    expect(find.text('Loading...'), findsNWidgets(2));

    pins.add(const {});
    await tester.pump();
    expect(find.text('Not set'), findsNWidgets(2));
    expect(find.text('Set a home pin to get started'), findsOneWidget);

    pins.addError(Exception('permission denied'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Unavailable'), findsNWidgets(2));
    expect(find.text('Home locations could not be loaded'), findsOneWidget);
  });

  testWidgets('updates from one pin to both pins and calculates distance', (
    tester,
  ) async {
    final pins = StreamController<Map<String, OurlyHomePin>>();
    addTearDown(pins.close);
    await tester.pumpWidget(_app(pins.stream));

    pins.add(const {'mine': _mine});
    await tester.pump();
    expect(find.text('14.5995, 120.9842'), findsOneWidget);
    expect(find.text("Partner's home pin is not set"), findsOneWidget);
    expect(find.byKey(const Key('home-locations-distance')), findsNothing);

    pins.add(const {'mine': _mine, 'partner': _partner});
    await tester.pump();
    expect(find.text('14.5995, 120.9842'), findsOneWidget);
    expect(find.text('14.6760, 121.0437'), findsOneWidget);
    expect(find.textContaining('km home-to-home'), findsOneWidget);
  });

  testWidgets('does not display an unshared partner pin and opens the map', (
    tester,
  ) async {
    var tapped = false;
    const privatePartner = OurlyHomePin(
      uid: 'partner',
      latitude: 14.6760,
      longitude: 121.0437,
      shared: false,
    );
    await tester.pumpWidget(
      _app(
        Stream.value(const {'mine': _mine, 'partner': privatePartner}),
        onTap: () => tapped = true,
      ),
    );
    await tester.pump();

    expect(find.text('14.5995, 120.9842'), findsOneWidget);
    expect(find.text("Partner's home pin is not set"), findsOneWidget);
    expect(find.byKey(const Key('home-locations-distance')), findsNothing);
    await tester.tap(find.byKey(const Key('home-locations-card')));
    expect(tapped, isTrue);
  });
}
