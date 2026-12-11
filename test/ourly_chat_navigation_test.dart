import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/widgets/ourly_chat_navigation.dart';

void main() {
  Widget shell() => MaterialApp(
    home: Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => pushOurlyConversation<void>(
              context,
              (_) => Scaffold(
                appBar: AppBar(
                  leading: BackButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  title: const Text('Private conversation'),
                ),
                body: const Column(
                  children: [
                    Expanded(child: Text('Messages')),
                    TextField(decoration: InputDecoration(hintText: 'Message')),
                  ],
                ),
              ),
            ),
            child: const Text('Open conversation'),
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          const NavigationDestination(icon: Icon(Icons.chat), label: 'Chat'),
        ],
        selectedIndex: 1,
      ),
    ),
  );

  testWidgets('conversation route hides tabs and back returns to Chat', (
    tester,
  ) async {
    await tester.pumpWidget(shell());
    expect(find.text('Chat'), findsOneWidget);
    await tester.tap(find.text('Open conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsNothing);
    expect(find.text('Private conversation'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Open conversation'), findsOneWidget);
  });

  testWidgets('Android system back returns from conversation to Chat', (
    tester,
  ) async {
    await tester.pumpWidget(shell());
    await tester.tap(find.text('Open conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Open conversation'), findsOneWidget);
  });
}
