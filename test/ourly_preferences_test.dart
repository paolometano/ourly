import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('chat appearance is stored per user and conversation', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = OurlyPreferences.instance;
    await preferences.initialize(observeBrightness: false);

    preferences.loadUser('alice');
    await preferences.addRecentEmoji('alice', '🥰');
    await preferences.addRecentEmoji('alice', '❤️');
    await preferences.toggleFavoriteEmoji('alice', '❤️');
    expect(preferences.recentEmojis, ['❤️', '🥰']);
    expect(preferences.favoriteEmojis, {'❤️'});

    preferences.loadUser('bob');
    expect(preferences.recentEmojis, isEmpty);
    expect(preferences.favoriteEmojis, isEmpty);
    preferences.loadUser('alice');
    expect(preferences.recentEmojis, ['❤️', '🥰']);
    expect(preferences.favoriteEmojis, {'❤️'});

    await preferences.setChatTheme('alice', 'couple-a', 'ocean');
    await preferences.setChatWallpaper('alice', 'couple-a', '/local/wall.jpg');
    await preferences.setChatWallpaperEffects(
      'alice',
      'couple-a',
      dim: 0.4,
      blur: 8,
    );
    await preferences.loadChatAppearance('bob', 'couple-a');
    expect(preferences.chatTheme, 'ourly');
    expect(preferences.chatWallpaperPath, isNull);

    await preferences.loadChatAppearance('alice', 'couple-a');
    expect(preferences.chatTheme, 'ocean');
    expect(preferences.chatWallpaperPath, '/local/wall.jpg');
    expect(preferences.chatWallpaperDim, 0.4);
    expect(preferences.chatWallpaperBlur, 8);

    await preferences.setChatTheme('alice', 'couple-b', 'lavender');
    await preferences.initialize(observeBrightness: false);
    preferences.loadUser('alice');
    expect(preferences.chatTheme, 'lavender');
    preferences.loadUser('bob');
    expect(preferences.chatTheme, 'ourly');
    preferences.loadUser('alice');
    expect(preferences.chatTheme, 'lavender');

    await preferences.resetChatAppearance('alice', 'couple-a');
    expect(preferences.chatTheme, 'ourly');
    expect(preferences.chatWallpaperPath, isNull);
  });

  testWidgets('global theme tokens update immediately and remain readable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = OurlyPreferences.instance;
    await preferences.initialize(observeBrightness: false);
    preferences.loadUser('theme-test-user');

    var rebuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: preferences,
          builder: (context, _) {
            rebuilds++;
            return Text(
              preferences.chatTheme,
              key: const ValueKey('current-theme'),
            );
          },
        ),
      ),
    );

    final initialRebuilds = rebuilds;
    await preferences.setChatTheme('theme-test-user', 'couple', 'ocean');
    await tester.pump();
    expect(find.text('ocean'), findsOneWidget);
    expect(rebuilds, greaterThan(initialRebuilds));

    double contrast(Color first, Color second) {
      final a = first.computeLuminance();
      final b = second.computeLuminance();
      final brightest = a > b ? a : b;
      final darkest = a > b ? b : a;
      return (brightest + 0.05) / (darkest + 0.05);
    }

    for (final theme in OurlyPreferences.chatThemes.keys) {
      await preferences.setChatTheme('theme-test-user', 'couple', theme);
      await preferences.setTheme(ThemeMode.light);
      expect(
        preferences.chatSentBubbleColor,
        isNot(preferences.chatReceivedBubbleColor),
        reason:
            '$theme uses complementary incoming/outgoing bubbles in light mode',
      );
      expect(
        contrast(
          preferences.chatBubbleTextColor,
          preferences.chatSentBubbleColor,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '$theme outgoing text contrast in light mode',
      );
      expect(
        contrast(
          preferences.chatBubbleTextColor,
          preferences.chatReceivedBubbleColor,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '$theme incoming text contrast in light mode',
      );
      expect(
        contrast(preferences.chatAccentColor, Colors.white),
        greaterThanOrEqualTo(4.5),
        reason: '$theme accent contrast on buttons',
      );

      await preferences.setTheme(ThemeMode.dark);
      expect(
        contrast(
          preferences.chatBubbleTextColor,
          preferences.chatSentBubbleColor,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '$theme outgoing text contrast in dark mode',
      );
      expect(
        contrast(
          preferences.chatBubbleTextColor,
          preferences.chatReceivedBubbleColor,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '$theme incoming text contrast in dark mode',
      );
      expect(
        preferences.chatSentBubbleColor,
        isNot(preferences.chatReceivedBubbleColor),
        reason: '$theme uses complementary incoming/outgoing bubbles',
      );
    }

    await preferences.setChatTheme('theme-test-user', 'couple', 'mint');
    await preferences.initialize(observeBrightness: false);
    preferences.loadUser('theme-test-user');
    expect(preferences.chatTheme, 'mint');
  });
}
