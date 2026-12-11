import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_streak_service.dart';
import 'package:our_app/widgets/ourly_streak_card.dart';

void main() {
  test('uses the shared Manila calendar day instead of device local time', () {
    expect(
      OurlyStreakService.dayKey(DateTime.parse('2026-10-30T15:59:59Z')),
      '2026-10-30',
    );
    expect(
      OurlyStreakService.dayKey(DateTime.parse('2026-10-30T16:00:00Z')),
      '2026-10-31',
    );
  });

  test('restore allowances are private to each member and reset by Manila month', () {
    final streak = OurlyStreak(
      restoreUsage: {
        'alice': (month: '2026-10', used: 5),
        'bob': (month: '2026-11', used: 2),
      },
    );
    expect(
      streak.restoresRemainingFor(
        'alice',
        DateTime.parse('2026-10-30T15:59:59Z'),
      ),
      0,
    );
    expect(
      streak.restoresRemainingFor(
        'alice',
        DateTime.parse('2026-10-31T16:00:00Z'),
      ),
      5,
    );
    expect(
      streak.restoresRemainingFor(
        'bob',
        DateTime.parse('2026-10-31T16:00:00Z'),
      ),
      3,
    );
  });

  testWidgets('streak card shows secured and waiting states', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyStreakCard(
            uid: 'alice',
            coupleId: 'couple',
            partnerUid: 'bob',
            onTap: () {},
            streakStream: Stream.value(
              OurlyStreak(
                current: 3,
                activeDates: {
                  'alice': OurlyStreakService.dayKey(DateTime.now()),
                  'bob': OurlyStreakService.dayKey(DateTime.now()),
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('3 day streak'), findsOneWidget);
    expect(find.text('You both kept it going today'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyStreakCard(
            uid: 'alice',
            coupleId: 'couple',
            partnerUid: 'bob',
            onTap: () {},
            streakStream: Stream.value(
              OurlyStreak(
                current: 3,
                activeDates: {
                  'alice': OurlyStreakService.dayKey(DateTime.now()),
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Waiting for your partner today'), findsOneWidget);
  });

  testWidgets('partner activity activates the streak immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OurlyStreakCard(
            uid: 'alice',
            coupleId: 'couple',
            partnerUid: 'bob',
            onTap: () {},
            streakStream: Stream.value(
              OurlyStreak(
                current: 1,
                activeDates: {'bob': OurlyStreakService.dayKey(DateTime.now())},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1 day streak'), findsOneWidget);
    expect(find.text('Your partner kept it going today'), findsOneWidget);
  });
}
