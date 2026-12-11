import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/ourly_firebase_app.dart';
import 'package:our_app/services/ourly_preferences.dart';
import 'package:our_app/services/ourly_updates.dart';

class _SignedOutAuth extends FirebaseAuthPlatform {
  int authStreamCreations = 0;

  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) => this;

  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;

  @override
  UserPlatform? get currentUser => null;

  @override
  Stream<UserPlatform?> authStateChanges() {
    authStreamCreations++;
    return Stream.value(null);
  }

  @override
  Future<UserCredentialPlatform> signInWithEmailAndPassword(
    String email,
    String password,
  ) async => throw FirebaseAuthException(
    code: 'wrong-password',
    message: 'The password is incorrect.',
  );

  @override
  Future<UserCredentialPlatform> createUserWithEmailAndPassword(
    String email,
    String password,
  ) async => throw FirebaseAuthException(
    code: 'email-already-in-use',
    message: 'This email is already in use.',
  );
}

Future<void> openLogin(WidgetTester tester) async {
  await tester.pumpWidget(
    OurlyApp(updateService: OurlyUpdateService(manifestUrl: '')),
  );
  await tester.pump(const Duration(milliseconds: 1800));
  await tester.pumpAndSettle();
  expect(find.text('Get Started'), findsOneWidget);
  await tester.tap(find.text('Get Started'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _SignedOutAuth();
  });

  testWidgets(
    'preference updates keep the auth subscription and form mounted',
    (tester) async {
      await openLogin(tester);
      final auth = FirebaseAuthPlatform.instance as _SignedOutAuth;
      final subscriptions = auth.authStreamCreations;
      await tester.enterText(find.byType(TextField).first, 'love@example.com');

      // Home also calls loadUser on mount. Its notification must not restart
      // auth, replace the screen with a spinner, and mount Home again.
      for (var i = 0; i < 3; i++) {
        OurlyPreferences.instance.loadUser('test-user');
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('love@example.com'), findsOneWidget);
        expect(auth.authStreamCreations, subscriptions);
      }

      OurlyPreferences.instance.loadUser(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'onboarding opens login and signup with the supplied Google logo',
    (tester) async {
      await openLogin(tester);
      void expectGoogleLogo() {
        final logo = tester.widget<Image>(find.byType(Image));
        expect((logo.image as AssetImage).assetName, 'assets/icon/google.png');
        expect(find.text('Google'), findsOneWidget);
      }

      expectGoogleLogo();
      expect(find.text('Remember me'), findsOneWidget);
      await tester.ensureVisible(find.text('Sign Up'));
      await tester.tap(find.text('Sign Up'));
      await tester.pumpAndSettle();
      expect(find.text('Create account'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(3));
      expectGoogleLogo();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('wrong-password notice is centered and dismissible', (
    tester,
  ) async {
    await openLogin(tester);
    await tester.enterText(find.byType(TextField).at(0), 'love@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'wrong-password');
    await tester.ensureVisible(find.text('Sign In'));
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();
    expect(find.text('The password is incorrect.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.getCenter(find.byType(AlertDialog)).dy, closeTo(300, 2));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signup shows an already-used email notice in the center', (
    tester,
  ) async {
    await openLogin(tester);
    await tester.ensureVisible(find.text('Sign Up'));
    await tester.tap(find.text('Sign Up'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Love');
    await tester.enterText(find.byType(TextField).at(1), 'love@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'our-password');
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('This email is already in use.'), findsOneWidget);
    expect(tester.getCenter(find.byType(AlertDialog)).dy, closeTo(300, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('forgot password requests an email through the centered notice', (
    tester,
  ) async {
    await openLogin(tester);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email first'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding and signup fit a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openLogin(tester);
    await tester.ensureVisible(find.text('Sign Up'));
    await tester.tap(find.text('Sign Up'));
    await tester.pumpAndSettle();
    expect(find.text('Create account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dark theme and Filipino labels apply without leaving the screen',
    (tester) async {
      await openLogin(tester);
      final preferences = OurlyPreferences.instance;
      await preferences.setTheme(ThemeMode.dark);
      await preferences.setLanguage('fil');
      await tester.pumpAndSettle();
      expect(find.text('Mag-sign in'), findsOneWidget);
      expect(find.text('Tandaan ako'), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
        Brightness.dark,
      );
      expect(tester.takeException(), isNull);
      await preferences.setLanguage('en');
      await preferences.setTheme(ThemeMode.light);
    },
  );
}
