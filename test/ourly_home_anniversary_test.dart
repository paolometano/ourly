import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_relationship.dart';
import 'package:our_app/services/ourly_location.dart';
import 'package:our_app/widgets/ourly_home_anniversary.dart';
import 'package:our_app/widgets/ourly_home_greeting_section.dart';
import 'package:our_app/widgets/ourly_home_distance.dart';

void main() {
  testWidgets('home anniversary reuses Days Together calculation', (
    tester,
  ) async {
    final since = DateTime(2020, 5, 12);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyHomeGreetingSection(
            greeting: 'Good morning',
            name: ', PAOLO',
            userAvatar: const CircleAvatar(),
            partnerAvatar: const CircleAvatar(),
            since: since,
            darkMode: false,
            textColor: Colors.black,
            distanceSection: Text('Distance Between Us'),
          ),
        ),
      ),
    );

    expect(find.text('Good morning, PAOLO! ☀️'), findsOneWidget);
    expect(find.text('Days Together'), findsOneWidget);
    expect(find.text('Distance Between Us'), findsOneWidget);
    expect(find.byKey(const Key('home-distance-section')), findsOneWidget);
    expect(
      find.text('${OurlyRelationship.daysTogether(since)}'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(find.byIcon(Icons.map_outlined), findsNothing);
    final dayCount = tester.widget<Text>(
      find.text('${OurlyRelationship.daysTogether(since)}'),
    );
    expect(dayCount.style?.fontSize, 28);
    for (final shortcut in ['Messages', 'Plans', 'Notes', 'Memories']) {
      expect(find.text(shortcut), findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('anniversary card fits on a narrow, scaled home layout', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: SizedBox(
                  width: 280,
                  child: OurlyHomeGreetingSection(
                    greeting: 'Good afternoon',
                    name: ', PAOLO',
                    userAvatar: const CircleAvatar(),
                    partnerAvatar: const CircleAvatar(),
                    since: DateTime(2020, 5, 12),
                    darkMode: false,
                    textColor: Colors.black,
                    distanceSection: const Text('Distance Between Us'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Days Together'), findsOneWidget);
    expect(find.text('Distance Between Us'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('anniversary metrics have matching heights at home widths', (
    tester,
  ) async {
    for (final viewportWidth in [320.0, 360.0, 400.0]) {
      final cardWidth = viewportWidth - 32;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: cardWidth,
                child: OurlyHomeMetricPair(
                  daysTogether: OurlyHomeAnniversary(
                    key: Key('days-together-card'),
                    since: DateTime(2020, 5, 12),
                  ),
                  nextMonthsary: Card(
                    key: const Key('next-monthsary-card'),
                    margin: EdgeInsets.zero,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 146),
                      child: const ListTile(
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        leading: Icon(Icons.celebration_rounded),
                        title: Text('Next: Anniversary'),
                        subtitle: Text('Oct 31 · 2 days'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byKey(const Key('days-together-card'))).height,
        tester.getSize(find.byKey(const Key('next-monthsary-card'))).height,
        reason: 'metric card heights at $viewportWidth px',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('home anniversary reflects an unset relationship date', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OurlyHomeGreetingSection(
            greeting: 'Good evening',
            name: ', PAOLO',
            userAvatar: CircleAvatar(),
            partnerAvatar: CircleAvatar(),
            since: null,
            darkMode: false,
            textColor: Colors.black,
            distanceSection: Text('Distance Between Us'),
          ),
        ),
      ),
    );

    expect(find.text('Good evening, PAOLO! ☀️'), findsOneWidget);
    expect(find.text('Days Together'), findsOneWidget);
    expect(find.text('Distance Between Us'), findsOneWidget);
    expect(find.text('Set date'), findsOneWidget);
    expect(find.text('Plans'), findsNothing);
    expect(find.text('Notes'), findsNothing);
    expect(find.text('Memories'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home distance stays visible and reacts to partner updates', (
    tester,
  ) async {
    final updates =
        StreamController<Map<String, Map<String, dynamic>>>.broadcast(
          sync: true,
        );
    final now = DateTime.now();
    Map<String, dynamic> location(double longitude) => {
      'sharingEnabled': true,
      'latitude': 14.5995,
      'longitude': longitude,
      'capturedAt': Timestamp.fromDate(now),
      'updatedAt': Timestamp.fromDate(now),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyHomeDistanceSection(
            uid: 'me',
            coupleId: 'couple',
            partnerUid: 'partner',
            locationStream: updates.stream,
            autoInitialize: false,
          ),
        ),
      ),
    );
    expect(find.text('Distance Between Us'), findsOneWidget);
    expect(find.text('Updating location…'), findsOneWidget);

    updates.add({'me': location(120.9842), 'partner': location(121.0842)});
    await tester.pump();
    expect(find.textContaining('km apart'), findsOneWidget);

    updates.add({'me': location(120.9842)});
    await tester.pump();
    expect(find.text('Distance Between Us'), findsOneWidget);
    expect(find.text("Waiting for partner's location"), findsOneWidget);
    await updates.close();
  });

  testWidgets(
    'home location states expose permission, consent, and stop actions',
    (tester) async {
      var action = '';
      Widget section(
        OurlyLocationSharingState state, {
        VoidCallback? onShare,
        VoidCallback? onStop,
        VoidCallback? onSettings,
      }) => MaterialApp(
        home: Scaffold(
          body: OurlyHomeDistanceSection(
            uid: 'me',
            coupleId: 'couple',
            partnerUid: 'partner',
            autoInitialize: false,
            initialSharingState: state,
            locationStream: const Stream.empty(),
            onShare: onShare,
            onStop: onStop,
            onOpenSettings: onSettings,
          ),
        ),
      );

      await tester.pumpWidget(
        section(
          OurlyLocationSharingState.permissionRequired,
          onShare: () => action = 'enable',
        ),
      );
      expect(find.text('Enable location to see your distance'), findsOneWidget);
      await tester.tap(find.text('Start Sharing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      expect(action, 'enable');

      await tester.pumpWidget(
        section(
          OurlyLocationSharingState.permissionBlocked,
          onSettings: () => action = 'settings',
        ),
      );
      await tester.tap(find.text('Settings'));
      expect(action, 'settings');

      await tester.pumpWidget(
        section(
          OurlyLocationSharingState.backgroundPermissionRequired,
          onSettings: () => action = 'background-settings',
        ),
      );
      expect(
        find.text('Allow location all the time for 24/7 sharing'),
        findsOneWidget,
      );
      await tester.tap(find.text('Allow 24/7'));
      expect(action, 'background-settings');

      await tester.pumpWidget(
        section(
          OurlyLocationSharingState.consentRequired,
          onShare: () => action = 'share',
        ),
      );
      expect(find.text('Share location to see your distance'), findsOneWidget);
      await tester.tap(find.text('Start Sharing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      expect(action, 'share');

      await tester.pumpWidget(
        section(
          OurlyLocationSharingState.sharing,
          onStop: () => action = 'stop',
        ),
      );
      await tester.tap(find.text('Stop Sharing'));
      expect(action, 'stop');
    },
  );
}
