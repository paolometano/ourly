// =============================================================================
// ourly_firebase_app.dart
// Purpose: Complete Ourly couples app (Flutter + Firebase) UI and logic.
// Screens: Splash, Welcome, Login, Home, Chat, Plans, Notes, Memories,
//          Add/Edit Memory, Profile, Settings, Notifications.
// =============================================================================
import 'dart:math';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'services/ourly_notifications.dart';
import 'widgets/home_content_previews.dart';
import 'widgets/ourly_live_map_page.dart';
import 'widgets/ourly_avatar.dart';
import 'widgets/ourly_profile_editor.dart';
import 'widgets/ourly_photo_viewport.dart';
import 'widgets/ourly_days_together.dart';
import 'widgets/ourly_media_message.dart';
import 'widgets/ourly_voice_recorder.dart';
import 'services/ourly_account.dart';
import 'services/ourly_media.dart';
import 'services/ourly_preferences.dart';
import 'services/ourly_plan_reminders.dart';
import 'services/ourly_relationship.dart';

// ---------------------------------------------------------------------------
// Design tokens
// ---------------------------------------------------------------------------
const pink = Color(0xFFF0558A);
Color get ink =>
    OurlyPreferences.instance.isDark ? Color(0xFFF8EDF3) : Color(0xFF2E2434);
Color get muted =>
    OurlyPreferences.instance.isDark ? Color(0xFFC4B5C0) : Color(0xFF8D8190);
Color get cream =>
    OurlyPreferences.instance.isDark ? Color(0xFF1B151D) : Color(0xFFFFF5F8);
Color get cardSurface =>
    OurlyPreferences.instance.isDark ? Color(0xFF2B222D) : Colors.white;
Color get sentSurface =>
    OurlyPreferences.instance.isDark ? Color(0xFF553045) : Color(0xFFFFDDE9);
const lilac = Color(0xFF8A7CF0);
const peach = Color(0xFFFF9A6B);
const mint = Color(0xFF4CC38A);
const sun = Color(0xFFF5B83D);
const sky = Color(0xFF5B8DEF);
const brandGradient = LinearGradient(
  colors: [Color(0xFFFF86B0), Color(0xFFF0457F)],
);

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "October 16, 2026"
String _fmtDate(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// "Oct 16, 2026"
String _shortDate(DateTime d) =>
    '${_months[d.month - 1].substring(0, 3)} ${d.day}, ${d.year}';

/// "9:12 AM" from a Firestore timestamp (empty while the server time is pending).
String _hm(Timestamp? ts) {
  if (ts == null) return '';
  final d = ts.toDate().toLocal();
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'PM' : 'AM'}';
}

/// Shortcut to a couple's sub-collection (messages, plans, notes, memories).
CollectionReference<Map<String, dynamic>> _col(String coupleId, String kind) =>
    FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .collection(kind);

// ---------------------------------------------------------------------------
// App root
// ---------------------------------------------------------------------------
class OurlyApp extends StatelessWidget {
  const OurlyApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OurlyPreferences.instance,
    builder: (_, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Ourly',
      themeMode: OurlyPreferences.instance.themeMode,
      theme: _theme(false),
      darkTheme: _theme(true),
      locale: Locale(OurlyPreferences.instance.language),
      supportedLocales: [Locale('en'), Locale('fil')],
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _Root(),
    ),
  );

  ThemeData _theme(bool dark) {
    final surface = dark ? Color(0xFF2B222D) : Colors.white;
    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: dark ? Color(0xFF1B151D) : Color(0xFFFFF5F8),
      colorScheme: ColorScheme.fromSeed(
        seedColor: pink,
        primary: pink,
        brightness: dark ? Brightness.dark : Brightness.light,
        surface: surface,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? Color(0xFF1B151D) : Color(0xFFFFF5F8),
        foregroundColor: dark ? Color(0xFFF8EDF3) : Color(0xFF2E2434),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 17),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: pink.withValues(alpha: .22)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: pink.withValues(alpha: .22)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: pink, width: 1.4),
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (state) =>
              state.contains(WidgetState.selected) ? pink : Color(0xFF8D8190),
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }
}

/// Shows the splash first, then routes by auth state (Welcome/Login or the app).
class _Root extends StatefulWidget {
  const _Root();
  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  late final Stream<User?> _authState;
  bool splash = true;
  bool started = false; // Welcome -> Login
  @override
  void initState() {
    super.initState();
    // Preferences rebuild MaterialApp; keep the auth subscription (and Home)
    // alive instead of returning to the loading screen on every rebuild.
    _authState = FirebaseAuth.instance.authStateChanges();
    Future.delayed(Duration(milliseconds: 1800), () {
      if (mounted) setState(() => splash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (splash) return _SplashPage();
    return StreamBuilder<User?>(
      stream: _authState,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) return _Loading();
        if (snap.data != null) {
          return _CoupleGate(
            key: ValueKey(snap.data!.uid),
            uid: snap.data!.uid,
          );
        }
        return started
            ? _AuthPage()
            : _WelcomePage(onStart: () => setState(() => started = true));
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// Creates/updates the signed-in user's profile document.
Future<void> _profile(User user) => OurlyAccount.syncProfile(user);

// ---------------------------------------------------------------------------
// Shared small widgets
// ---------------------------------------------------------------------------
/// Icon painted with the brand gradient.
class _GradIcon extends StatelessWidget {
  const _GradIcon(this.icon, this.size);
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) => ShaderMask(
    shaderCallback: (r) => brandGradient.createShader(r),
    child: Icon(icon, size: size, color: Colors.white),
  );
}

/// Text painted with the brand gradient.
class _GradText extends StatelessWidget {
  const _GradText(this.text, this.size);
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => ShaderMask(
    shaderCallback: (r) => brandGradient.createShader(r),
    child: Text(
      text,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: Colors.white,
        letterSpacing: -.5,
      ),
    ),
  );
}

/// Primary pill button with the pink gradient.
class _PinkButton extends StatelessWidget {
  const _PinkButton({required this.label, required this.onTap, this.icon});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? .55 : 1,
    child: Container(
      height: 54,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: brandGradient,
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .30),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OurlyText(
                  label,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (icon != null) ...[
                  SizedBox(width: 10),
                  Icon(icon, color: Colors.white, size: 20),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Round gradient "+" button used in page headers.
class _RoundAdd extends StatelessWidget {
  const _RoundAdd({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: brandGradient,
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .30),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Icon(Icons.add_rounded, color: Colors.white, size: 28),
    ),
  );
}

/// Big page title with an optional add button (Plans / Notes / Memories).
class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title, this.onAdd});
  final String title;
  final VoidCallback? onAdd;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
    child: Row(
      children: [
        Expanded(
          child: OurlyText(
            title,
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: ink,
            ),
          ),
        ),
        if (onAdd != null) _RoundAdd(onTap: onAdd!),
      ],
    ),
  );
}

/// Horizontal pill filter row.
class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.options,
    required this.selected,
    required this.onSelect,
  });
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: 20),
      itemCount: options.length,
      separatorBuilder: (_, _) => SizedBox(width: 8),
      itemBuilder: (_, i) {
        final on = options[i] == selected;
        return GestureDetector(
          onTap: () => onSelect(options[i]),
          child: AnimatedContainer(
            duration: Duration(milliseconds: 180),
            padding: EdgeInsets.symmetric(horizontal: 20),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? pink : cardSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: on ? pink : Color(0xFFF1DCE6)),
            ),
            child: OurlyText(
              options[i],
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
                color: on ? Colors.white : ink,
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Icon + color per plan/note category (matches the mockup tiles).
(IconData, Color) _catStyle(String? cat) {
  switch (cat) {
    case 'Class':
      return (Icons.school_rounded, sun);
    case 'Personal':
      return (Icons.person_rounded, mint);
    case 'Special':
      return (Icons.favorite_rounded, pink);
    case 'Ideas':
      return (Icons.lightbulb_rounded, sky);
    case 'Lists':
      return (Icons.checklist_rounded, pink);
    case 'Notes':
      return (Icons.sticky_note_2_rounded, sun);
    default:
      return (Icons.event_rounded, lilac);
  }
}

/// White list row with a colored icon tile (used for plans, notes and "Today").
class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.title,
    required this.subtitle,
    required this.category,
    this.trailing,
    this.onTap,
  });
  final String title, subtitle;
  final String? category;
  final String? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final (icon, color) = _catStyle(category);
    return Container(
      margin: EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .05),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 26),
                ),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                          color: ink,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.only(top: 3),
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: muted),
                          ),
                        ),
                    ],
                  ),
                ),
                if (trailing != null)
                  Text(
                    trailing!,
                    style: TextStyle(fontSize: 11.5, color: muted),
                  )
                else if (onTap != null)
                  Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: SelectableText(message, textAlign: TextAlign.center),
    ),
  );
}

void _toast(BuildContext context, String message) {
  FocusManager.instance.primaryFocus?.unfocus();
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      alignment: Alignment.center,
      backgroundColor: cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: Icon(Icons.info_outline_rounded, color: pink, size: 34),
      title: OurlyText(
        'Notice',
        textAlign: TextAlign.center,
        style: TextStyle(color: ink, fontWeight: FontWeight.w800),
      ),
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: ink, height: 1.5),
      ),
      scrollable: true,
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: OurlyText('OK'),
        ),
      ],
    ),
  );
}

Future<bool> _runAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  final ready = Completer<BuildContext>();
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        if (!ready.isCompleted) ready.complete(ctx);
        return PopScope(
          canPop: false,
          child: Dialog(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(width: 20),
                  OurlyText('Please wait...'),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  final dialog = await ready.future;
  Object? error;
  try {
    await action();
  } catch (caught) {
    error = caught;
  }
  if (dialog.mounted) Navigator.pop(dialog);
  if (error != null && context.mounted) _toast(context, '$error');
  return error == null;
}

Future<void> _chooseTheme(BuildContext context) async {
  final selected = await showDialog<ThemeMode>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: OurlyText('Theme'),
      children: ThemeMode.values
          .map(
            (mode) => ListTile(
              title: OurlyText(
                mode.name[0].toUpperCase() + mode.name.substring(1),
              ),
              trailing: mode == OurlyPreferences.instance.themeMode
                  ? Icon(Icons.check_rounded, color: pink)
                  : null,
              onTap: () => Navigator.pop(ctx, mode),
            ),
          )
          .toList(),
    ),
  );
  if (selected != null) await OurlyPreferences.instance.setTheme(selected);
}

String _themeLabel() {
  final name = OurlyPreferences.instance.themeMode.name;
  return name[0].toUpperCase() + name.substring(1);
}

Future<void> _copyInvite(BuildContext context, String coupleId) async {
  try {
    final couple = await FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .get();
    if (List<String>.from(couple.data()?['memberIds'] ?? []).length >= 2) {
      if (context.mounted)
        _toast(context, 'Your partner is already connected.');
      return;
    }
    final code = couple.data()?['inviteCode'] as String?;
    if (code == null) throw Exception('No invitation is available.');
    await Clipboard.setData(ClipboardData(text: code));
    if (context.mounted) _toast(context, 'Invitation code copied');
  } catch (error) {
    if (context.mounted) _toast(context, '$error');
  }
}

Future<void> _chooseLanguage(BuildContext context) async {
  final selected = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: OurlyText('App Language'),
      children: [
        ListTile(
          title: Text('English'),
          trailing: OurlyPreferences.instance.language == 'en'
              ? Icon(Icons.check)
              : null,
          onTap: () => Navigator.pop(ctx, 'en'),
        ),
        ListTile(
          title: Text('Filipino'),
          trailing: OurlyPreferences.instance.language == 'fil'
              ? Icon(Icons.check)
              : null,
          onTap: () => Navigator.pop(ctx, 'fil'),
        ),
      ],
    ),
  );
  if (selected != null) await OurlyPreferences.instance.setLanguage(selected);
}

Future<void> _accountDetails(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: OurlyText('Connected Account'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(user.displayName ?? 'You'),
          SizedBox(height: 8),
          Text(user.email ?? ''),
          SizedBox(height: 8),
          Text(
            user.providerData
                .map(
                  (provider) => provider.providerId == 'google.com'
                      ? 'Google'
                      : 'Email & password',
                )
                .toSet()
                .join(', '),
          ),
          SizedBox(height: 8),
          Text(user.emailVerified ? 'Email verified' : 'Email not verified'),
        ],
      ),
      actions: [
        if (!user.emailVerified && user.email != null)
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final ok = await _runAction(context, user.sendEmailVerification);
              if (ok && context.mounted)
                _toast(context, 'Verification email sent');
            },
            child: OurlyText('Verify email'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: OurlyText('Close'),
        ),
      ],
    ),
  );
}

Future<void> _deleteAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: OurlyText('Delete Account'),
      content: Text(
        'Delete your account, profile, and shared location? Shared memories stay with your partner. This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: OurlyText('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: OurlyText('Delete', style: TextStyle(color: Colors.redAccent)),
        ),
      ],
    ),
  );
  if (!context.mounted || confirmed != true) return;
  String? password;
  final usesPassword = user.providerData.any(
    (provider) => provider.providerId == 'password',
  );
  if (usesPassword) {
    password = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordPrompt(),
    );
    if (password == null || password.isEmpty || !context.mounted) return;
  }
  final ok = await _runAction(context, () async {
    if (usesPassword) {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: user.email!, password: password!),
      );
    } else if (user.providerData.any(
      (provider) => provider.providerId == 'google.com',
    )) {
      if (kIsWeb) {
        await user.reauthenticateWithPopup(GoogleAuthProvider());
      } else {
        await GoogleSignIn.instance.initialize(
          serverClientId: '690158846394-85jt72mqaptfjoj3djkmb6vtijtjni57.apps.googleusercontent.com',
        );
        final account = await GoogleSignIn.instance.authenticate();
        await user.reauthenticateWithCredential(
          GoogleAuthProvider.credential(
            idToken: account.authentication.idToken,
          ),
        );
      }
    } else {
      throw Exception(
        'Sign in again with your provider before deleting your account.',
      );
    }
    // Stop token/profile writes before deleting the private account document.
    try {
      await OurlyNotifications.instance.unregisterForUser(user.uid);
    } catch (error) {
      debugPrint('Notification cleanup after deletion failed: $error');
    }
    await OurlyAccount.deleteAccount();
    OurlyPreferences.instance.loadUser(null);
  });
  if (ok && context.mounted)
    Navigator.of(context).popUntil((route) => route.isFirst);
}

class _PasswordPrompt extends StatefulWidget {
  @override
  State<_PasswordPrompt> createState() => _PasswordPromptState();
}

class _PasswordPromptState extends State<_PasswordPrompt> {
  final _password = TextEditingController();
  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Confirm your password'),
    content: TextField(
      controller: _password,
      obscureText: true,
      autofocus: true,
      decoration: InputDecoration(
        labelText: OurlyPreferences.instance.translate('Password'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: OurlyText('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _password.text),
        child: OurlyText('Continue'),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Splash + Welcome
// ---------------------------------------------------------------------------
class _SplashPage extends StatelessWidget {
  const _SplashPage();
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: OurlyPreferences.instance.isDark
              ? [Color(0xFF2B222D), Color(0xFF382232)]
              : [Color(0xFFFFF3F8), Color(0xFFFFD3E4)],
        ),
      ),
      child: Stack(
        children: [
          // Soft "cloud" shape at the bottom of the screen.
          Positioned(
            bottom: -80,
            left: -60,
            right: -60,
            child: Container(
              height: 300,
              decoration: BoxDecoration(
                color: cardSurface.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(220),
              ),
            ),
          ),
          Positioned(
            top: 90,
            left: 40,
            child: Icon(
              Icons.favorite_rounded,
              color: Color(0x33F0558A),
              size: 36,
            ),
          ),
          Positioned(
            top: 150,
            right: 36,
            child: Icon(
              Icons.favorite_rounded,
              color: Color(0x33F0558A),
              size: 26,
            ),
          ),
          Positioned(
            bottom: 120,
            right: 60,
            child: Icon(
              Icons.favorite_rounded,
              color: Color(0x44F0558A),
              size: 30,
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _GradIcon(Icons.favorite_rounded, 120),
                SizedBox(height: 8),
                _GradText('Ourly', 56),
                SizedBox(height: 14),
                OurlyText(
                  'A special space\nfor us ♥',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 16, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Decorative rotated "photo" card for the welcome collage.
class _CollageCard extends StatelessWidget {
  const _CollageCard({
    required this.angle,
    required this.w,
    required this.h,
    required this.colors,
    required this.icon,
  });
  final double angle, w, h;
  final List<Color> colors;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: angle,
    child: Container(
      width: w,
      height: h,
      padding: EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .18),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
            ),
          ),
          child: Center(
            child: Icon(
              icon,
              color: Colors.white.withValues(alpha: .85),
              size: 38,
            ),
          ),
        ),
      ),
    ),
  );
}

class _WelcomePage extends StatefulWidget {
  const _WelcomePage({required this.onStart});
  final VoidCallback onStart;
  @override
  State<_WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<_WelcomePage> {
  final controller = PageController();
  int page = 0;
  static const slides = [
    (
      'Keep what\nmatters, together',
      'Chat, plan, save memories, and\nbuild your story in one place.',
    ),
    (
      'Plan your days\nwith each other',
      'Share dates, classes and little\nreminders in one calendar.',
    ),
    (
      'Save every\nlittle moment',
      'Keep photos, notes and ideas in\nyour own private space.',
    ),
  ];
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned(
                    left: 8,
                    top: 40,
                    child: _CollageCard(
                      angle: -.08,
                      w: 150,
                      h: 135,
                      colors: [Color(0xFFFFC27A), Color(0xFFF0658F)],
                      icon: Icons.wb_twilight_rounded,
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 0,
                    child: _CollageCard(
                      angle: .07,
                      w: 150,
                      h: 200,
                      colors: [Color(0xFFFFB38A), Color(0xFFB36BD6)],
                      icon: Icons.favorite_rounded,
                    ),
                  ),
                  Positioned(
                    left: 36,
                    bottom: 6,
                    child: _CollageCard(
                      angle: -.04,
                      w: 140,
                      h: 125,
                      colors: [Color(0xFFFFD39A), Color(0xFFEF7BA0)],
                      icon: Icons.landscape_rounded,
                    ),
                  ),
                  Positioned(
                    right: 28,
                    bottom: 0,
                    child: _CollageCard(
                      angle: .05,
                      w: 130,
                      h: 135,
                      colors: [Color(0xFFFF9CBF), Color(0xFF8A7CF0)],
                      icon: Icons.favorite_border_rounded,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: MediaQuery.sizeOf(context).width < 360 ? 260 : 190,
              child: PageView.builder(
                controller: controller,
                itemCount: slides.length,
                onPageChanged: (i) => setState(() => page = i),
                itemBuilder: (_, i) => Column(
                  children: [
                    Text(
                      slides[i].$1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        color: ink,
                        height: 1.15,
                      ),
                    ),
                    SizedBox(height: 12),
                    Text(
                      slides[i].$2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: muted,
                        fontSize: 14.5,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                slides.length,
                (i) => AnimatedContainer(
                  duration: Duration(milliseconds: 200),
                  margin: EdgeInsets.symmetric(horizontal: 3),
                  height: 7,
                  width: i == page ? 20 : 7,
                  decoration: BoxDecoration(
                    color: i == page ? pink : Color(0xFFF3C6D8),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
            SizedBox(height: 22),
            _PinkButton(
              label: 'Get Started',
              icon: Icons.arrow_forward_rounded,
              onTap: widget.onStart,
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Login / Register
// ---------------------------------------------------------------------------
class _AuthPage extends StatefulWidget {
  const _AuthPage();
  @override
  State<_AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<_AuthPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController();
  bool register = false, busy = false, hide = true;
  bool remember = OurlyPreferences.instance.remember;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  /// Email/password or Google sign-in, then makes sure the user profile exists.
  Future<void> submit({bool google = false}) async {
    setState(() => busy = true);
    try {
      UserCredential credential;
      if (google) {
        if (kIsWeb) {
          credential = await FirebaseAuth.instance.signInWithPopup(
            GoogleAuthProvider(),
          );
        } else {
          await GoogleSignIn.instance.initialize(
            serverClientId: '690158846394-85jt72mqaptfjoj3djkmb6vtijtjni57.apps.googleusercontent.com',
          );
          final account = await GoogleSignIn.instance.authenticate();
          final auth = account.authentication;
          credential = await FirebaseAuth.instance.signInWithCredential(
            GoogleAuthProvider.credential(idToken: auth.idToken),
          );
        }
      } else if (register) {
        credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email.text.trim(),
          password: password.text,
        );
        await credential.user!.updateDisplayName(name.text.trim());
        await credential.user!.reload();
      } else {
        credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email.text.trim(),
          password: password.text,
        );
      }
      await _profile(FirebaseAuth.instance.currentUser ?? credential.user!);
      await OurlyNotifications.instance.registerForUser(
        (FirebaseAuth.instance.currentUser ?? credential.user!).uid,
      );
    } catch (e) {
      if (mounted)
        _toast(
          context,
          e is FirebaseAuthException ? (e.message ?? e.code) : '$e',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Sends a Firebase password-reset email to the typed address.
  Future<void> forgot() async {
    final address = email.text.trim();
    if (address.isEmpty) {
      _toast(context, 'Enter your email first');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: address);
      if (mounted) _toast(context, 'Password reset email sent ♡');
    } catch (e) {
      if (mounted)
        _toast(
          context,
          e is FirebaseAuthException ? (e.message ?? e.code) : '$e',
        );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: 26, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 430),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _GradIcon(Icons.favorite_border_rounded, 38),
                    SizedBox(width: 8),
                    _GradText('Ourly', 42),
                  ],
                ),
                SizedBox(height: 14),
                OurlyText(
                  register
                      ? 'Create your\naccount ♥'
                      : 'Welcome back\nto our space ♥',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 16, height: 1.35),
                ),
                SizedBox(height: 32),
                if (register) ...[
                  TextField(
                    controller: name,
                    decoration: InputDecoration(
                      hintText: OurlyPreferences.instance.translate(
                        'Your name',
                      ),
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  SizedBox(height: 12),
                ],
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    hintText: OurlyPreferences.instance.translate('Email'),
                    prefixIcon: Icon(Icons.mail_outline_rounded),
                  ),
                ),
                SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: hide,
                  decoration: InputDecoration(
                    hintText: OurlyPreferences.instance.translate('Password'),
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => hide = !hide),
                      icon: Icon(
                        hide
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Checkbox(
                            value: remember,
                            activeColor: pink,
                            onChanged: (v) {
                              setState(() => remember = v ?? true);
                              OurlyPreferences.instance.setRemember(remember);
                            },
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                        SizedBox(width: 8),
                        OurlyText(
                          'Remember me',
                          style: TextStyle(fontSize: 13, color: ink),
                        ),
                      ],
                    ),
                    TextButton(
                      onPressed: busy ? null : forgot,
                      child: OurlyText(
                        'Forgot password?',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 14),
                _PinkButton(
                  label: register ? 'Create account' : 'Sign In',
                  onTap: busy ? null : () => submit(),
                ),
                SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(child: Divider(color: Color(0xFFF0DCE6))),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: OurlyText(
                        'or continue with',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    ),
                    Expanded(child: Divider(color: Color(0xFFF0DCE6))),
                  ],
                ),
                SizedBox(height: 18),
                SizedBox(
                  height: 54,
                  child: OutlinedButton(
                    onPressed: busy ? null : () => submit(google: true),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: cardSurface,
                      side: BorderSide(color: Color(0xFFF5DCE6)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                          'assets/icon/google.png',
                          width: 24,
                          height: 24,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                        ),
                        SizedBox(width: 12),
                        OurlyText(
                          'Google',
                          style: TextStyle(
                            color: ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 22),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 8,
                  children: [
                    OurlyText(
                      register
                          ? 'Already have an account? '
                          : "Don't have an account? ",
                      style: TextStyle(color: muted, fontSize: 13.5),
                    ),
                    GestureDetector(
                      onTap: busy
                          ? null
                          : () => setState(() => register = !register),
                      child: OurlyText(
                        register ? 'Sign In' : 'Sign Up',
                        style: TextStyle(
                          color: pink,
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Couple gate + pairing
// ---------------------------------------------------------------------------
class _CoupleGate extends StatefulWidget {
  const _CoupleGate({super.key, required this.uid});
  final String uid;

  @override
  State<_CoupleGate> createState() => _CoupleGateState();
}

class _CoupleGateState extends State<_CoupleGate> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _profileStream;

  @override
  void initState() {
    super.initState();
    _profileStream = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.uid)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _profileStream,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return _ErrorView(message: '${snapshot.error}');
          if (!snapshot.hasData) return _Loading();
          final coupleId = snapshot.data!.data()?['coupleId'] as String?;
          return coupleId == null
              ? _PairPage(uid: widget.uid)
              : _HomeShell(
                  key: ValueKey(coupleId),
                  uid: widget.uid,
                  coupleId: coupleId,
                );
        },
      );
}

class _PairPage extends StatefulWidget {
  const _PairPage({required this.uid});
  final String uid;
  @override
  State<_PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<_PairPage> {
  final code = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  /// Creates a new couple space + invite code for this user.
  Future<void> create() async {
    setState(() => busy = true);
    try {
      final db = FirebaseFirestore.instance;
      final couple = db.collection('couples').doc();
      final invite = List.generate(
        8,
        (_) => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[Random.secure().nextInt(32)],
      ).join();
      final batch = db.batch();
      batch.set(couple, {
        'memberIds': [widget.uid],
        'inviteCode': invite,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.set(db.collection('invites').doc(invite), {
        'coupleId': couple.id,
        'createdBy': widget.uid,
      });
      batch.set(db.collection('users').doc(widget.uid), {
        'coupleId': couple.id,
      }, SetOptions(merge: true));
      await batch.commit();
    } catch (e) {
      if (mounted) _toast(context, '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Joins a partner's couple space with their invite code (transaction-safe).
  Future<void> join() async {
    final inviteCode = code.text.trim().toUpperCase();
    if (inviteCode.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      await OurlyAccount.joinInvite(inviteCode);
    } catch (error) {
      if (mounted) _toast(context, '$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: [
        IconButton(
          tooltip: 'Your account',
          icon: OurlyAvatar(uid: widget.uid, radius: 17),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => _SettingsPage(uid: widget.uid)),
          ),
        ),
        IconButton(
          onPressed: () async {
            await OurlyNotifications.instance.unregisterForUser(widget.uid);
            await FirebaseAuth.instance.signOut();
          },
          icon: Icon(Icons.logout),
        ),
      ],
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 440),
          child: Column(
            children: [
              _GradIcon(Icons.favorite_rounded, 80),
              SizedBox(height: 16),
              OurlyText(
                'Your space together',
                style: TextStyle(
                  fontSize: 29,
                  fontWeight: FontWeight.bold,
                  color: ink,
                ),
              ),
              SizedBox(height: 8),
              OurlyText(
                'Create a private space, or join your partner with their code.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
              SizedBox(height: 30),
              _PinkButton(
                label: 'Create our space',
                onTap: busy ? null : create,
              ),
              SizedBox(height: 28),
              OurlyText(
                'OR JOIN WITH A CODE',
                style: TextStyle(
                  color: muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 12),
              TextField(
                controller: code,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  hintText: OurlyPreferences.instance.translate(
                    '8-character invite code',
                  ),
                ),
              ),
              SizedBox(height: 12),
              _PinkButton(label: 'Join my partner', onTap: busy ? null : join),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Resolves the partner's display name (falls back to "My Love" if unavailable).
class _PartnerBuilder extends StatelessWidget {
  const _PartnerBuilder({
    required this.coupleId,
    required this.uid,
    required this.builder,
  });
  final String coupleId, uid;
  final Widget Function(BuildContext, String) builder;
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('couples')
            .doc(coupleId)
            .snapshots(),
        builder: (context, couple) {
          final members = List<String>.from(
            couple.data?.data()?['memberIds'] ?? [],
          );
          final partnerId = members.firstWhere(
            (m) => m != uid,
            orElse: () => '',
          );
          if (partnerId.isEmpty) return builder(context, 'My Love');
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('couples')
                .doc(coupleId)
                .collection('profiles')
                .doc(partnerId)
                .snapshots(),
            builder: (context, user) => builder(
              context,
              (user.data?.data()?['name'] as String?) ?? 'My Love',
            ),
          );
        },
      );
}

// ---------------------------------------------------------------------------
// Home shell + bottom navigation
// ---------------------------------------------------------------------------
class _HomeShell extends StatefulWidget {
  const _HomeShell({super.key, required this.uid, required this.coupleId});
  final String uid, coupleId;
  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int tab = 0;
  @override
  void initState() {
    super.initState();
    OurlyNotifications.instance.selectedTab.addListener(_onNotificationTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _onNotificationTab();
        OurlyPreferences.instance.loadUser(widget.uid);
        final user = FirebaseAuth.instance.currentUser;
        if (user != null) {
          unawaited(
            OurlyAccount.syncProfile(
              user,
              coupleId: widget.coupleId,
            ).catchError((Object error) {
              if (mounted) _toast(context, 'Unable to sync profile: $error');
            }),
          );
        }
        OurlyNotifications.instance.registerForUser(widget.uid);
      }
    });
  }

  void _onNotificationTab() {
    final next = OurlyNotifications.instance.selectedTab.value;
    if (mounted && next != null && next >= 0 && next < 5) {
      setState(() => tab = next);
    }
  }

  @override
  void dispose() {
    OurlyNotifications.instance.selectedTab.removeListener(_onNotificationTab);
    super.dispose();
  }

  static const labels = ['Home', 'Chat', 'Plans', 'Notes', 'Memories'];
  static const outline = [
    Icons.home_outlined,
    Icons.chat_bubble_outline_rounded,
    Icons.calendar_month_outlined,
    Icons.sticky_note_2_outlined,
    Icons.photo_library_outlined,
  ];
  static const filled = [
    Icons.home_rounded,
    Icons.chat_bubble_rounded,
    Icons.calendar_month_rounded,
    Icons.sticky_note_2_rounded,
    Icons.photo_library_rounded,
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: tab,
      children: [
        _Dashboard(
          uid: widget.uid,
          coupleId: widget.coupleId,
          onNavigate: (i) => setState(() => tab = i),
        ),
        _ChatPage(
          uid: widget.uid,
          coupleId: widget.coupleId,
          onBack: () => setState(() => tab = 0),
        ),
        _PlansPage(coupleId: widget.coupleId, uid: widget.uid),
        _NotesPage(coupleId: widget.coupleId, uid: widget.uid),
        _MemoriesPage(coupleId: widget.coupleId, uid: widget.uid),
      ],
    ),
    bottomNavigationBar: Container(
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .10),
            blurRadius: 18,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Row(
            children: List.generate(5, (i) {
              final on = i == tab;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => tab = i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        on ? filled[i] : outline[i],
                        size: 26,
                        color: on ? pink : Color(0xFF9B8F99),
                      ),
                      SizedBox(height: 3),
                      OurlyText(
                        labels[i],
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                          color: on ? pink : Color(0xFF9B8F99),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Home dashboard
// ---------------------------------------------------------------------------
class _Dashboard extends StatefulWidget {
  const _Dashboard({
    required this.uid,
    required this.coupleId,
    required this.onNavigate,
  });
  final String uid, coupleId;
  final ValueChanged<int> onNavigate;

  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> {
  String get uid => widget.uid;
  String get coupleId => widget.coupleId;
  ValueChanged<int> get onNavigate => widget.onNavigate;
  late Stream<List<HomePreviewItem>> plans, notes, memories;

  @override
  void initState() {
    super.initState();
    _watchContent();
  }

  @override
  void didUpdateWidget(covariant _Dashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coupleId != coupleId) _watchContent();
  }

  void _watchContent() {
    plans = _watch('plans');
    notes = _watch('notes', limit: 3);
    memories = _watch('memories', limit: 6);
  }

  Stream<List<HomePreviewItem>> _watch(String kind, {int? limit}) {
    Query<Map<String, dynamic>> query = _col(
      coupleId,
      kind,
    ).orderBy('createdAt', descending: true);
    if (limit != null) query = query.limit(limit);
    return query.snapshots().map(
      (snapshot) => snapshot.docs.map((doc) {
        final data = doc.data();
        return HomePreviewItem(
          title: data['title'] as String? ?? 'Untitled',
          body: data['body'] as String? ?? '',
          time: data['time'] as String? ?? '',
          date: (data['date'] as Timestamp?)?.toDate(),
          createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
          photoUrl: data['photoUrl'] as String?,
          videoUrl: data['videoUrl'] as String?,
        );
      }).toList(),
    );
  }

  String _greeting() {
    final h = DateTime.now().hour;
    return h < 12
        ? 'Good morning'
        : (h < 18 ? 'Good afternoon' : 'Good evening');
  }

  Widget _shortcut(
    IconData icon,
    String label,
    Color color,
    VoidCallback tap,
  ) => Expanded(
    child: GestureDetector(
      onTap: tap,
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(icon, color: color, size: 30),
          ),
          SizedBox(height: 8),
          OurlyText(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          // Top bar: logo, notifications, profile avatar.
          Row(
            children: [
              Icon(Icons.favorite_border_rounded, color: pink, size: 28),
              SizedBox(width: 6),
              OurlyText(
                'Ourly',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: pink,
                ),
              ),
              Spacer(),
              IconButton(
                tooltip: 'Our live map',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        OurlyLiveMapPage(uid: uid, coupleId: coupleId),
                  ),
                ),
                icon: Icon(Icons.map_outlined, color: ink),
              ),
              IconButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => _NotificationsPage()),
                ),
                icon: Icon(
                  Icons.notifications_none_rounded,
                  color: ink,
                  size: 27,
                ),
              ),
              GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ProfilePage(uid: uid, coupleId: coupleId),
                  ),
                ),
                child: Container(
                  padding: EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: brandGradient,
                  ),
                  child: OurlyAvatar(uid: uid, radius: 17),
                ),
              ),
            ],
          ),
          SizedBox(height: 18),
          // Greeting card.
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('users')
                .doc(uid)
                .snapshots(),
            builder: (context, snap) {
              final full = (snap.data?.data()?['name'] as String?) ?? '';
              final first = full.trim().isEmpty
                  ? ''
                  : ', ${full.trim().split(' ').first}';
              return Container(
                padding: EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: OurlyPreferences.instance.isDark
                        ? [Color(0xFF553045), Color(0xFF392C47)]
                        : [Color(0xFFFFE3EE), Color(0xFFFFD0E2)],
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_greeting()}$first! ☀️',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: ink,
                            ),
                          ),
                          SizedBox(height: 6),
                          OurlyText(
                            'Another day with you ♥',
                            style: TextStyle(
                              color: pink,
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 92,
                      height: 64,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            child: OurlyAvatar(uid: uid, radius: 30),
                          ),
                          Positioned(
                            right: 0,
                            child: OurlyPartnerAvatar(
                              uid: uid,
                              coupleId: coupleId,
                              radius: 30,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          SizedBox(height: 22),
          Row(
            children: [
              _shortcut(
                Icons.chat_bubble_rounded,
                'Messages',
                sky,
                () => onNavigate(1),
              ),
              _shortcut(
                Icons.calendar_month_rounded,
                'Plans',
                pink,
                () => onNavigate(2),
              ),
              _shortcut(
                Icons.sticky_note_2_rounded,
                'Notes',
                sun,
                () => onNavigate(3),
              ),
              _shortcut(
                Icons.photo_library_rounded,
                'Memories',
                lilac,
                () => onNavigate(4),
              ),
            ],
          ),
          SizedBox(height: 26),
          HomeContentPreviews(
            plans: plans,
            notes: notes,
            memories: memories,
            onNavigate: onNavigate,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat
// ---------------------------------------------------------------------------
class _ChatPage extends StatefulWidget {
  const _ChatPage({
    required this.uid,
    required this.coupleId,
    required this.onBack,
  });
  final String uid, coupleId;
  final VoidCallback onBack;
  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> {
  final controller = TextEditingController();
  bool sending = false;

  Future<void> _call({bool video = false}) async {
    try {
      await OurlyAccount.openCall(widget.uid, widget.coupleId, video: video);
    } catch (error) {
      if (mounted) _toast(context, '$error');
    }
  }

  Future<void> _chatOptions() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.person_outline),
              title: OurlyText('Partner profile'),
              onTap: () => Navigator.pop(ctx, 'profile'),
            ),
            ListTile(
              leading: Icon(Icons.map_outlined),
              title: OurlyText('Our live map'),
              onTap: () => Navigator.pop(ctx, 'map'),
            ),
            ListTile(
              leading: Icon(Icons.link_rounded),
              title: OurlyText('Copy invitation code'),
              onTap: () => Navigator.pop(ctx, 'invite'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    try {
      if (choice == 'map') {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                OurlyLiveMapPage(uid: widget.uid, coupleId: widget.coupleId),
          ),
        );
      } else if (choice == 'invite') {
        await _copyInvite(context, widget.coupleId);
      } else {
        final partner = await OurlyAccount.partner(widget.uid, widget.coupleId);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(partner?['name'] as String? ?? 'My Love'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OurlyPartnerAvatar(
                  uid: widget.uid,
                  coupleId: widget.coupleId,
                  radius: 40,
                ),
                SizedBox(height: 16),
                Text(
                  (partner?['phone'] as String?)?.isNotEmpty == true
                      ? partner!['phone'] as String
                      : 'Your partner has not shared a phone number yet.',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: OurlyText('Close'),
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (mounted) _toast(context, '$error');
    }
  }

  Future<void> _attachments() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.photo_outlined),
              title: OurlyText('Photo'),
              onTap: () => Navigator.pop(ctx, 'image'),
            ),
            ListTile(
              leading: Icon(Icons.videocam_outlined),
              title: OurlyText('Video'),
              onTap: () => Navigator.pop(ctx, 'video'),
            ),
            ListTile(
              leading: Icon(Icons.mic_none),
              title: OurlyText('Voice note'),
              onTap: () => Navigator.pop(ctx, 'audio'),
            ),
            ListTile(
              leading: Icon(Icons.share_location),
              title: OurlyText('Our live map'),
              onTap: () => Navigator.pop(ctx, 'map'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'audio') {
      await _voiceNote();
    } else if (choice == 'map') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              OurlyLiveMapPage(uid: widget.uid, coupleId: widget.coupleId),
        ),
      );
    } else {
      await _pickAttachment(video: choice == 'video');
    }
  }

  Future<void> _pickAttachment({bool video = false}) async {
    if (sending) return;
    try {
      final picker = ImagePicker();
      final file = video
          ? await picker.pickVideo(
              source: ImageSource.gallery,
              maxDuration: Duration(minutes: 2),
            )
          : await picker.pickImage(
              source: ImageSource.gallery,
              imageQuality: 75,
              maxWidth: 1400,
            );
      if (!mounted || file == null) return;
      await _sendAttachment(file, video ? 'video' : 'image');
    } catch (error) {
      if (mounted) _toast(context, 'Unable to send attachment: $error');
    }
  }

  Future<void> _sendAttachment(XFile file, String type) async {
    if (sending) throw Exception('Wait for the previous message to finish.');
    final caption = controller.text.trim();
    setState(() => sending = true);
    try {
      final url = await OurlyMedia.upload(file, type: type);
      await _col(widget.coupleId, 'messages').add({
        'text': caption,
        'senderId': widget.uid,
        'createdAt': FieldValue.serverTimestamp(),
        'type': type,
        'mediaUrl': url,
      });
      if (mounted && controller.text.trim() == caption) controller.clear();
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _voiceNote() async {
    if (sending) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          OurlyVoiceRecorder(onSend: (file) => _sendAttachment(file, 'audio')),
    );
  }

  Future<void> _emoji() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 280,
          child: GridView.count(
            crossAxisCount: 6,
            padding: EdgeInsets.all(16),
            children:
                [
                      '💕',
                      '❤️',
                      '🥰',
                      '😘',
                      '😊',
                      '😍',
                      '💗',
                      '🫶',
                      '🤗',
                      '💋',
                      '😂',
                      '🥹',
                      '🌹',
                      '✨',
                      '🌅',
                      '🎉',
                      '👍',
                      '🙏',
                      '🥺',
                      '😴',
                      '☀️',
                      '🌙',
                      '🏡',
                      '💌',
                    ]
                    .map(
                      (emoji) => IconButton(
                        onPressed: () => Navigator.pop(ctx, emoji),
                        icon: Text(emoji, style: TextStyle(fontSize: 28)),
                      ),
                    )
                    .toList(),
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final selection = controller.selection;
    final start = selection.isValid ? selection.start : controller.text.length;
    final end = selection.isValid ? selection.end : controller.text.length;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(start, end, selected),
      selection: TextSelection.collapsed(offset: start + selected.length),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// Sends the typed message to Firestore (restores the text if it fails).
  Future<void> send() async {
    final value = controller.text.trim();
    if (value.isEmpty || sending) return;
    controller.clear();
    setState(() => sending = true);
    try {
      await _col(widget.coupleId, 'messages').add({
        'text': value,
        'senderId': widget.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      controller.text = value;
      if (mounted) _toast(context, '$e');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  /// Header: back, partner avatar + name, call icons.
  Widget _header() => Container(
    color: cardSurface,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, 6, 8, 10),
        child: Row(
          children: [
            IconButton(
              onPressed: widget.onBack,
              icon: Icon(Icons.arrow_back_rounded, color: ink),
            ),
            Container(
              padding: EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: brandGradient,
              ),
              child: OurlyPartnerAvatar(
                uid: widget.uid,
                coupleId: widget.coupleId,
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: _PartnerBuilder(
                coupleId: widget.coupleId,
                uid: widget.uid,
                builder: (_, name) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$name ♥',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: ink,
                        fontSize: 16.5,
                      ),
                    ),
                    OurlyText(
                      'Our private chat',
                      style: TextStyle(
                        fontSize: 12,
                        color: mint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              onPressed: () => _call(),
              icon: Icon(Icons.call_rounded, color: pink),
            ),
            IconButton(
              onPressed: () => _call(video: true),
              icon: Icon(Icons.videocam_rounded, color: pink),
            ),
            IconButton(
              onPressed: _chatOptions,
              icon: Icon(Icons.more_vert_rounded, color: ink),
            ),
          ],
        ),
      ),
    ),
  );

  /// One message bubble with its time underneath.
  Widget _bubble(Map<String, dynamic> data, bool mine) {
    final time = _hm(data['createdAt'] as Timestamp?);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .74,
            ),
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: mine ? sentSurface : cardSurface,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(mine ? 20 : 5),
                bottomRight: Radius.circular(mine ? 5 : 20),
              ),
              boxShadow: [
                BoxShadow(
                  color: pink.withValues(alpha: .06),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (data['mediaUrl'] is String)
                  OurlyMediaMessage(
                    url: data['mediaUrl'] as String,
                    type: data['type'] as String? ?? 'image',
                  ),
                if ((data['text'] as String? ?? '').isNotEmpty)
                  Text(
                    data['text'] as String,
                    style: TextStyle(color: ink, fontSize: 15, height: 1.3),
                  ),
              ],
            ),
          ),
          if (time.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 3, left: 4, right: 4),
              child: Text(
                time,
                style: TextStyle(fontSize: 10.5, color: Color(0xFF9A8E98)),
              ),
            ),
        ],
      ),
    );
  }

  /// Composer: plus, text field with emoji/image icons, mic -> send when typing.
  Widget _composer() => Container(
    color: cardSurface,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            GestureDetector(
              onTap: sending ? null : _attachments,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: pink, width: 1.6),
                ),
                child: Icon(Icons.add_rounded, color: pink),
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                enabled: !sending,
                inputFormatters: [LengthLimitingTextInputFormatter(5000)],
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => send(),
                decoration: InputDecoration(
                  hintText: OurlyPreferences.instance.translate(
                    'Type a message...',
                  ),
                  fillColor: cardSurface,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        onPressed: _emoji,
                        icon: Icon(Icons.emoji_emotions_outlined, color: muted),
                      ),
                      IconButton(
                        onPressed: sending ? null : () => _pickAttachment(),
                        icon: Icon(Icons.image_outlined, color: muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (_, v, _) {
                final typing = v.text.trim().isNotEmpty;
                return GestureDetector(
                  onTap: typing
                      ? (sending ? null : send)
                      : (sending ? null : _voiceNote),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: brandGradient,
                    ),
                    child: Icon(
                      typing ? Icons.send_rounded : Icons.mic_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _header(),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _col(
            widget.coupleId,
            'messages',
          ).orderBy('createdAt', descending: true).limit(100).snapshots(),
          builder: (context, snap) {
            if (snap.hasError) return _ErrorView(message: '${snap.error}');
            if (!snap.hasData) return _Loading();
            final docs = snap.data!.docs;
            if (docs.isEmpty)
              return Center(
                child: OurlyText(
                  'Say hello to your favorite person ♡',
                  style: TextStyle(color: muted),
                ),
              );
            return ListView.builder(
              reverse: true,
              padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
              itemCount: docs.length,
              itemBuilder: (context, i) {
                final data = docs[i].data();
                return _bubble(data, data['senderId'] == widget.uid);
              },
            );
          },
        ),
      ),
      _composer(),
    ],
  );
}

// ---------------------------------------------------------------------------
// Plans / Notes editor (bottom sheet shared by both)
// ---------------------------------------------------------------------------
/// Opens the add/edit sheet for a plan or a note. [kind] is 'plans' or 'notes'.
Future<void> _showItemEditor(
  BuildContext context, {
  required String kind,
  required String coupleId,
  required String uid,
  DocumentSnapshot<Map<String, dynamic>>? doc,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: cardSurface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) =>
        _ItemEditorSheet(kind: kind, coupleId: coupleId, uid: uid, doc: doc),
  );
}

class _ItemEditorSheet extends StatefulWidget {
  const _ItemEditorSheet({
    required this.kind,
    required this.coupleId,
    required this.uid,
    this.doc,
  });
  final String kind, coupleId, uid;
  final DocumentSnapshot<Map<String, dynamic>>? doc;

  @override
  State<_ItemEditorSheet> createState() => _ItemEditorSheetState();
}

class _ItemEditorSheetState extends State<_ItemEditorSheet> {
  late final TextEditingController title, body;
  late String category, time;
  DateTime? date;
  bool busy = false;
  bool get isPlan => widget.kind == 'plans';
  String get label => isPlan ? 'plan' : 'note';
  List<String> get cats =>
      isPlan ? ['Class', 'Personal', 'Special'] : ['Notes', 'Ideas', 'Lists'];

  @override
  void initState() {
    super.initState();
    final data = widget.doc?.data();
    title = TextEditingController(text: data?['title'] as String? ?? '');
    body = TextEditingController(text: data?['body'] as String? ?? '');
    date = (data?['date'] as Timestamp?)?.toDate();
    time = data?['time'] as String? ?? '';
    category = data?['category'] as String? ?? cats.first;
    if (!cats.contains(category)) category = cats.first;
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    if (title.text.trim().isEmpty) {
      _toast(context, 'Please add a title');
      return;
    }
    setState(() => busy = true);
    try {
      final ref =
          widget.doc?.reference ?? _col(widget.coupleId, widget.kind).doc();
      final reminder = isPlan && date != null
          ? planReminderAt(date!, time, DateTime.now())
          : null;
      await ref.set({
        'title': title.text.trim(),
        'body': body.text.trim(),
        'authorId': widget.doc?.data()?['authorId'] ?? widget.uid,
        'category': category,
        'updatedAt': FieldValue.serverTimestamp(),
        if (widget.doc == null) 'createdAt': FieldValue.serverTimestamp(),
        if (date != null) 'date': Timestamp.fromDate(date!),
        if (isPlan)
          'remindAt': reminder == null
              ? FieldValue.delete()
              : Timestamp.fromDate(reminder),
        if (isPlan && time.isNotEmpty) 'time': time,
      }, SetOptions(merge: true));
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to save: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove() async {
    if (busy || widget.doc == null) return;
    setState(() => busy = true);
    try {
      await widget.doc!.reference.delete();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to delete: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.doc == null ? 'New $label ♡' : 'Edit $label',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                ),
                if (widget.doc != null)
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: busy ? null : remove,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.redAccent,
                    ),
                  ),
              ],
            ),
            SizedBox(height: 12),
            TextField(
              controller: title,
              decoration: InputDecoration(
                hintText: OurlyPreferences.instance.translate('Title'),
              ),
            ),
            SizedBox(height: 10),
            TextField(
              controller: body,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: OurlyPreferences.instance.translate(
                  'Write something...',
                ),
              ),
            ),
            SizedBox(height: 14),
            Wrap(
              spacing: 8,
              children: cats
                  .map(
                    (c) => ChoiceChip(
                      label: Text(c),
                      selected: c == category,
                      selectedColor: pink,
                      labelStyle: TextStyle(
                        color: c == category ? Colors.white : ink,
                        fontWeight: FontWeight.w700,
                      ),
                      showCheckmark: false,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => category = c),
                    ),
                  )
                  .toList(),
            ),
            if (isPlan) ...[
              SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              final chosen = await showDatePicker(
                                context: context,
                                initialDate: date ?? DateTime.now(),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (mounted && chosen != null)
                                setState(() => date = chosen);
                            },
                      icon: Icon(Icons.calendar_today_rounded, size: 18),
                      label: Text(
                        date == null ? 'Choose date' : _shortDate(date!),
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              final chosen = await showTimePicker(
                                context: context,
                                initialTime: TimeOfDay.now(),
                              );
                              if (mounted && chosen != null)
                                setState(() => time = chosen.format(context));
                            },
                      icon: Icon(Icons.schedule_rounded, size: 18),
                      label: OurlyText(time.isEmpty ? 'Add time' : time),
                    ),
                  ),
                ],
              ),
            ],
            if (isPlan)
              Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Reminder: 15 minutes before the selected time (9:00 AM if no time is set).',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            SizedBox(height: 18),
            _PinkButton(
              label: busy ? 'Saving...' : 'Save',
              onTap: busy ? null : save,
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Plans (calendar + list)
// ---------------------------------------------------------------------------
class _PlansPage extends StatefulWidget {
  const _PlansPage({required this.coupleId, required this.uid});
  final String coupleId, uid;
  @override
  State<_PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<_PlansPage> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? selected;
  String filter = 'All';

  bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Month grid with today / selected / has-plan indicators.
  Widget _calendar(Set<DateTime> planDays) {
    final lead =
        DateTime(month.year, month.month, 1).weekday % 7; // Sunday-first grid
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final rows = ((lead + daysInMonth) / 7).ceil();
    final today = DateTime.now();
    Widget cell(DateTime day) {
      final inMonth = day.month == month.month;
      final isSel = selected != null && _same(day, selected!);
      final isToday = _same(day, today);
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => selected = isSel ? null : day),
          child: SizedBox(
            height: 44,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: isSel ? brandGradient : null,
                  color: !isSel && isToday ? Color(0xFFFFE4EE) : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: isSel || isToday
                            ? FontWeight.w800
                            : FontWeight.w500,
                        color: isSel
                            ? Colors.white
                            : (inMonth
                                  ? (isToday ? pink : ink)
                                  : Color(0xFFCFC4CC)),
                      ),
                    ),
                    if (planDays.contains(day))
                      Container(
                        margin: EdgeInsets.only(top: 2),
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSel ? Colors.white : pink,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: EdgeInsets.symmetric(horizontal: 20),
      padding: EdgeInsets.fromLTRB(8, 8, 8, 10),
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: pink.withValues(alpha: .06),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => setState(
                  () => month = DateTime(month.year, month.month - 1),
                ),
                icon: Icon(Icons.chevron_left_rounded, color: ink),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    '${_months[month.month - 1]} ${month.year}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: ink,
                    ),
                  ),
                ),
              ),
              IconButton(
                onPressed: () => setState(
                  () => month = DateTime(month.year, month.month + 1),
                ),
                icon: Icon(Icons.chevron_right_rounded, color: ink),
              ),
            ],
          ),
          Row(
            children: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
                .map(
                  (d) => Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          SizedBox(height: 4),
          for (var w = 0; w < rows; w++)
            Row(
              children: [
                for (var d = 0; d < 7; d++)
                  cell(DateTime(month.year, month.month, 1 - lead + w * 7 + d)),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageHeader(
          title: 'Plans',
          onAdd: () => _showItemEditor(
            context,
            kind: 'plans',
            coupleId: widget.coupleId,
            uid: widget.uid,
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _col(
              widget.coupleId,
              'plans',
            ).orderBy('createdAt', descending: true).snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return _ErrorView(message: '${snap.error}');
              if (!snap.hasData) return _Loading();
              final all = List.of(snap.data!.docs);
              // Sort by plan date (undated plans last).
              all.sort((a, b) {
                final x = (a.data()['date'] as Timestamp?)?.toDate(),
                    y = (b.data()['date'] as Timestamp?)?.toDate();
                if (x == null && y == null) return 0;
                if (x == null) return 1;
                if (y == null) return -1;
                return x.compareTo(y);
              });
              final planDays = <DateTime>{};
              for (final d in all) {
                final dt = (d.data()['date'] as Timestamp?)?.toDate();
                if (dt != null)
                  planDays.add(DateTime(dt.year, dt.month, dt.day));
              }
              final shown = all.where((d) {
                final data = d.data();
                if (filter != 'All' && data['category'] != filter) return false;
                if (selected != null) {
                  final dt = (data['date'] as Timestamp?)?.toDate();
                  if (dt == null || !_same(dt, selected!)) return false;
                }
                return true;
              }).toList();
              return ListView(
                padding: EdgeInsets.only(bottom: 24),
                children: [
                  _calendar(planDays),
                  SizedBox(height: 14),
                  _FilterChips(
                    options: ['All', 'Class', 'Personal', 'Special'],
                    selected: filter,
                    onSelect: (v) => setState(() => filter = v),
                  ),
                  SizedBox(height: 14),
                  if (shown.isEmpty)
                    Padding(
                      padding: EdgeInsets.all(30),
                      child: Center(
                        child: OurlyText(
                          'No plans here yet ♡',
                          style: TextStyle(color: muted),
                        ),
                      ),
                    ),
                  for (final d in shown)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: Builder(
                        builder: (_) {
                          final data = d.data();
                          final dt = (data['date'] as Timestamp?)?.toDate();
                          final time = data['time'] as String? ?? '';
                          final sub = [
                            if (time.isNotEmpty) time,
                            if (dt != null) _shortDate(dt),
                          ].join(' • ');
                          return _ItemTile(
                            title: data['title'] as String? ?? '',
                            subtitle: sub,
                            category: data['category'] as String?,
                            onTap: () => _showItemEditor(
                              context,
                              kind: 'plans',
                              coupleId: widget.coupleId,
                              uid: widget.uid,
                              doc: d,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Notes
// ---------------------------------------------------------------------------
class _NotesPage extends StatefulWidget {
  const _NotesPage({required this.coupleId, required this.uid});
  final String coupleId, uid;
  @override
  State<_NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<_NotesPage> {
  String filter = 'All';
  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageHeader(
          title: 'Notes',
          onAdd: () => _showItemEditor(
            context,
            kind: 'notes',
            coupleId: widget.coupleId,
            uid: widget.uid,
          ),
        ),
        _FilterChips(
          options: ['All', 'Notes', 'Ideas', 'Lists'],
          selected: filter,
          onSelect: (v) => setState(() => filter = v),
        ),
        SizedBox(height: 14),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _col(
              widget.coupleId,
              'notes',
            ).orderBy('createdAt', descending: true).snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return _ErrorView(message: '${snap.error}');
              if (!snap.hasData) return _Loading();
              // Notes saved before categories existed count as "Notes".
              final docs = snap.data!.docs
                  .where(
                    (d) =>
                        filter == 'All' ||
                        (d.data()['category'] as String? ?? 'Notes') == filter,
                  )
                  .toList();
              if (docs.isEmpty)
                return Center(
                  child: OurlyText(
                    'Your notes start here ♡',
                    style: TextStyle(color: muted, fontSize: 16),
                  ),
                );
              return ListView.builder(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final d = docs[i];
                  final data = d.data();
                  final created = (data['createdAt'] as Timestamp?)?.toDate();
                  final preview = (data['body'] as String? ?? '').replaceAll(
                    '\n',
                    ' ',
                  );
                  return _ItemTile(
                    title: data['title'] as String? ?? '',
                    subtitle: preview.isEmpty
                        ? (created == null ? '' : _shortDate(created))
                        : preview,
                    category: data['category'] as String? ?? 'Notes',
                    trailing: preview.isEmpty || created == null
                        ? null
                        : _shortDate(created),
                    onTap: () => _showItemEditor(
                      context,
                      kind: 'notes',
                      coupleId: widget.coupleId,
                      uid: widget.uid,
                      doc: d,
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Memories (photo grid) + viewer + editor
// ---------------------------------------------------------------------------
class _MemoriesPage extends StatefulWidget {
  const _MemoriesPage({required this.coupleId, required this.uid});
  final String coupleId, uid;
  @override
  State<_MemoriesPage> createState() => _MemoriesPageState();
}

class _MemoriesPageState extends State<_MemoriesPage> {
  String filter = 'Photos';
  void _openEditor([DocumentSnapshot<Map<String, dynamic>>? doc]) =>
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _MemoryEditorPage(
            coupleId: widget.coupleId,
            uid: widget.uid,
            doc: doc,
          ),
        ),
      );
  void _open(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data()!;
    if (data['videoUrl'] is String) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OurlyVideoPage(url: data['videoUrl'] as String),
        ),
      );
    } else if (data['photoUrl'] is String) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _PhotoViewer(
            url: data['photoUrl'] as String,
            tag: doc.id,
            title: data['title'] as String? ?? '',
            caption: data['body'] as String? ?? '',
            onEdit: () => _openEditor(doc),
          ),
        ),
      );
    } else {
      _openEditor(doc);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageHeader(title: 'Memories', onAdd: _openEditor),
        _FilterChips(
          options: ['Photos', 'Videos', 'All'],
          selected: filter,
          onSelect: (v) => setState(() => filter = v),
        ),
        SizedBox(height: 14),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _col(
              widget.coupleId,
              'memories',
            ).orderBy('createdAt', descending: true).snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return _ErrorView(message: 'Unable to load memories.');
              if (!snapshot.hasData)
                return Center(child: CircularProgressIndicator());
              final docs = snapshot.data!.docs
                  .where(
                    (doc) =>
                        filter == 'All' ||
                        (filter == 'Photos'
                            ? doc.data()['photoUrl'] is String
                            : doc.data()['videoUrl'] is String),
                  )
                  .toList();
              if (docs.isEmpty)
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _GradIcon(Icons.favorite_border_rounded, 56),
                      SizedBox(height: 12),
                      OurlyText(
                        'Your memories start here ♡',
                        style: TextStyle(fontSize: 18, color: ink),
                      ),
                      SizedBox(height: 6),
                      OurlyText(
                        'Tap + to add your first one',
                        style: TextStyle(color: muted),
                      ),
                    ],
                  ),
                );
              return GridView.builder(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final doc = docs[i], data = doc.data();
                  final url = data['photoUrl'] as String?;
                  final video = data['videoUrl'] is String;
                  return Semantics(
                    label: data['title'] as String? ?? 'Memory',
                    button: true,
                    child: GestureDetector(
                      onTap: () => _open(doc),
                      onLongPress: () => _openEditor(doc),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: url != null
                            ? Hero(
                                tag: doc.id,
                                child: Image.network(
                                  url,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: cardSurface,
                                    child: Icon(
                                      Icons.broken_image,
                                      color: pink,
                                    ),
                                  ),
                                ),
                              )
                            : Container(
                                padding: EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xFFFFC1D6),
                                      Color(0xFFC9B8F8),
                                    ],
                                  ),
                                ),
                                child: Center(
                                  child: video
                                      ? Icon(
                                          Icons.play_circle_fill_rounded,
                                          size: 44,
                                          color: Colors.white,
                                        )
                                      : Text(
                                          data['title'] as String? ?? '',
                                          textAlign: TextAlign.center,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Color(0xFF2E2434),
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                ),
                              ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

/// Full-screen photo viewer: pinch to zoom, drag to pan, tap to close.
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({
    required this.url,
    required this.tag,
    required this.title,
    required this.caption,
    required this.onEdit,
  });
  final String url, tag, title, caption;
  final VoidCallback onEdit;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.pop(context),
            child: Center(
              child: Hero(
                tag: tag,
                child: OurlyPhotoViewport(image: NetworkImage(url)),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () {
                    Navigator.pop(context);
                    onEdit();
                  },
                  icon: Icon(Icons.edit_outlined, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
        if (caption.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              child: Container(
                padding: EdgeInsets.fromLTRB(20, 30, 20, 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Text(
                  caption,
                  style: TextStyle(color: Colors.white, fontSize: 15),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// "Add Memory" / edit screen: big photo, thumbnails, title, date, notes, privacy.
class _MemoryEditorPage extends StatefulWidget {
  const _MemoryEditorPage({
    required this.coupleId,
    required this.uid,
    this.doc,
  });
  final String coupleId, uid;
  final DocumentSnapshot<Map<String, dynamic>>? doc;
  @override
  State<_MemoryEditorPage> createState() => _MemoryEditorPageState();
}

class _MemoryEditorPageState extends State<_MemoryEditorPage> {
  late final TextEditingController title, body;
  DateTime? date;
  Uint8List? pickedBytes;
  String? existingUrl, existingVideoUrl;
  XFile? pickedFile;
  bool pickedVideo = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final d = widget.doc?.data();
    title = TextEditingController(text: d?['title'] as String? ?? '');
    body = TextEditingController(text: d?['body'] as String? ?? '');
    date = (d?['date'] as Timestamp?)?.toDate() ?? DateTime.now();
    existingUrl = d?['photoUrl'] as String?;
    existingVideoUrl = d?['videoUrl'] as String?;
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  /// Pick either a photo or video while keeping the same memory editor.
  Future<void> pick() async {
    if (busy) return;
    final video = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.photo_outlined),
              title: OurlyText('Photo'),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: Icon(Icons.videocam_outlined),
              title: OurlyText('Video'),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (!mounted || video == null) return;
    try {
      final picker = ImagePicker();
      final file = video
          ? await picker.pickVideo(
              source: ImageSource.gallery,
              maxDuration: Duration(minutes: 2),
            )
          : await picker.pickImage(
              source: ImageSource.gallery,
              imageQuality: 75,
              maxWidth: 1400,
            );
      if (file == null) return;
      if (await file.length() > (video ? 50 : 10) * 1024 * 1024)
        throw Exception(
          video ? 'Choose a video under 50 MB.' : 'Choose a photo under 10 MB.',
        );
      final bytes = video ? null : await file.readAsBytes();
      if (mounted)
        setState(() {
          pickedFile = file;
          pickedVideo = video;
          pickedBytes = bytes;
        });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to select media: $error');
    }
  }

  /// Uploads the photo (if any) and saves the memory document.
  Future<void> save() async {
    if (busy) return;
    if (title.text.trim().isEmpty) {
      _toast(context, 'Please add a title');
      return;
    }
    setState(() => busy = true);
    try {
      final ref =
          widget.doc?.reference ?? _col(widget.coupleId, 'memories').doc();
      String? uploadedUrl;
      if (pickedFile != null)
        uploadedUrl = await OurlyMedia.upload(
          pickedFile!,
          type: pickedVideo ? 'video' : 'image',
        );
      await ref.set({
        'title': title.text.trim(),
        'body': body.text.trim(),
        'authorId': widget.doc?.data()?['authorId'] ?? widget.uid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (widget.doc == null) 'createdAt': FieldValue.serverTimestamp(),
        if (date != null) 'date': Timestamp.fromDate(date!),
        if (uploadedUrl != null && !pickedVideo) 'photoUrl': uploadedUrl,
        if (uploadedUrl != null && !pickedVideo)
          'videoUrl': FieldValue.delete(),
        if (uploadedUrl != null && pickedVideo) 'videoUrl': uploadedUrl,
        if (uploadedUrl != null && pickedVideo) 'photoUrl': FieldValue.delete(),
      }, SetOptions(merge: true));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _toast(context, '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Deletes the memory after confirmation.
  Future<void> remove() async {
    if (busy || widget.doc == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: OurlyText('Delete memory?'),
        content: OurlyText('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: OurlyText('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: OurlyText(
              'Delete',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.doc!.reference.delete();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to delete memory: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _photoImage({BoxFit fit = BoxFit.cover}) {
    if (pickedVideo || (pickedFile == null && existingVideoUrl != null))
      return ColoredBox(
        color: cardSurface,
        child: Center(
          child: Icon(Icons.videocam_rounded, color: pink, size: 48),
        ),
      );
    return pickedBytes != null
        ? Image.memory(pickedBytes!, fit: fit)
        : Image.network(
            existingUrl!,
            fit: fit,
            errorBuilder: (_, _, _) =>
                Icon(Icons.broken_image_outlined, color: pink),
          );
  }

  Widget _label(String t) => Padding(
    padding: EdgeInsets.only(top: 16, bottom: 6),
    child: Text(
      t,
      style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final hasPhoto =
        pickedFile != null || existingUrl != null || existingVideoUrl != null;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: Icon(Icons.arrow_back_rounded),
        ),
        title: Text(
          widget.doc == null ? 'Add Memory' : 'Edit Memory',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: GestureDetector(
              onTap: busy ? null : save,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: brandGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: busy
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : OurlyText(
                        'Save',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 30),
        children: [
          // Large photo preview (tap to choose).
          GestureDetector(
            onTap: pick,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: SizedBox(
                height: 220,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasPhoto)
                      _photoImage()
                    else
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFFFFE1EB), Color(0xFFE6DCFB)],
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _GradIcon(Icons.add_photo_alternate_rounded, 48),
                            SizedBox(height: 8),
                            OurlyText(
                              'Tap to add a photo or video',
                              style: TextStyle(
                                color: muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (pickedFile != null)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            pickedFile = null;
                            pickedVideo = false;
                            pickedBytes = null;
                          }),
                          child: CircleAvatar(
                            radius: 14,
                            backgroundColor: Colors.black54,
                            child: Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(height: 12),
          Row(
            children: [
              if (hasPhoto)
                Container(
                  width: 64,
                  height: 64,
                  margin: EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: pink, width: 2),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _photoImage(),
                  ),
                ),
              GestureDetector(
                onTap: pick,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: cardSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Color(0xFFF1DCE6)),
                  ),
                  child: Icon(Icons.add_rounded, color: muted, size: 28),
                ),
              ),
            ],
          ),
          if (existingVideoUrl != null && pickedFile == null)
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OurlyVideoPage(url: existingVideoUrl!),
                ),
              ),
              icon: Icon(Icons.play_circle_outline),
              label: OurlyText('Play video'),
            ),
          _label('Title'),
          TextField(
            controller: title,
            decoration: InputDecoration(
              hintText: OurlyPreferences.instance.translate('Sunset date 🌅'),
            ),
          ),
          _label('Date'),
          GestureDetector(
            onTap: () async {
              final chosen = await showDatePicker(
                context: context,
                initialDate: date ?? DateTime.now(),
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
              );
              if (mounted && chosen != null) setState(() => date = chosen);
            },
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 18, vertical: 17),
              decoration: BoxDecoration(
                color: cardSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Color(0xFFF5DCE6)),
              ),
              child: Row(
                children: [
                  Text(
                    date == null ? 'Choose date' : _fmtDate(date!),
                    style: TextStyle(color: ink),
                  ),
                  Spacer(),
                  Icon(Icons.calendar_today_rounded, size: 18, color: muted),
                ],
              ),
            ),
          ),
          _label('Notes'),
          TextField(
            controller: body,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: "A day I'll always remember. ♥",
            ),
          ),
          SizedBox(height: 14),
          Row(
            children: [
              Icon(Icons.info_outline_rounded, color: muted, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: OurlyText(
                  'Private to us',
                  style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                ),
              ),
              Tooltip(
                message: 'Memories are always private to your shared space',
                child: Switch(value: true, onChanged: null),
              ),
            ],
          ),
          if (widget.doc != null)
            TextButton.icon(
              onPressed: busy ? null : remove,
              icon: Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              label: OurlyText(
                'Delete memory',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Profile, Settings, Notifications
// ---------------------------------------------------------------------------
/// Dialog to change the display name (updates Auth + Firestore profile).
Future<void> _editName(BuildContext context, String uid) async {
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => OurlyProfileEditor(uid: uid)),
  );
}

/// Small bold section title used in Settings / Notifications.
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(4, 18, 4, 8),
    child: OurlyText(
      text,
      style: TextStyle(fontWeight: FontWeight.w800, color: ink, fontSize: 14.5),
    ),
  );
}

/// Rounded white card that groups menu rows.
class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: cardSurface,
      borderRadius: BorderRadius.circular(18),
      boxShadow: [
        BoxShadow(
          color: pink.withValues(alpha: .05),
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
      ],
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          children[i],
          if (i < children.length - 1)
            Divider(height: 1, indent: 58, color: Color(0xFFF6EAF0)),
        ],
      ],
    ),
  );
}

/// One row inside a [_MenuCard]. Pass [trailing] for a switch/value, otherwise a chevron is shown.
class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.title,
    this.color = pink,
    this.value,
    this.subtitle,
    this.trailing,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final Color color;
  final String? value, subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(18),
    onTap: onTap,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .13),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OurlyText(
                  title,
                  style: TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 14.5,
                  ),
                ),
                if (subtitle != null)
                  Text(subtitle!, style: TextStyle(color: muted, fontSize: 12)),
              ],
            ),
          ),
          if (value != null)
            Padding(
              padding: EdgeInsets.only(right: 4),
              child: OurlyText(
                value!,
                style: TextStyle(color: muted, fontSize: 13),
              ),
            ),
          trailing ??
              (onTap != null
                  ? Icon(Icons.chevron_right_rounded, color: muted)
                  : SizedBox.shrink()),
        ],
      ),
    ),
  );
}

/// Page scaffold with a centered title and back arrow (Profile / Settings / Notifications).
class _SubPage extends StatelessWidget {
  const _SubPage({
    required this.title,
    required this.child,
    this.centered = false,
  });
  final String title;
  final Widget child;
  final bool centered;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Icon(Icons.arrow_back_rounded),
      ),
      centerTitle: centered,
      title: OurlyText(
        title,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
      ),
    ),
    body: child,
  );
}

class _ProfilePage extends StatelessWidget {
  const _ProfilePage({required this.uid, required this.coupleId});
  final String uid, coupleId;

  /// Live count of a collection (optionally only docs with a photo).
  Widget _count(String kind, {bool photosOnly = false}) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _col(coupleId, kind).snapshots(),
        builder: (_, snap) {
          final docs = snap.data?.docs ?? [];
          final n = photosOnly
              ? docs.where((d) => d.data()['photoUrl'] is String).length
              : docs.length;
          return Text(
            '$n',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: ink,
            ),
          );
        },
      );

  Widget _stat(IconData icon, Color color, String label, Widget value) =>
      Expanded(
        child: Container(
          padding: EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardSurface,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: pink.withValues(alpha: .05),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
                    value,
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OurlyPreferences.instance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) => _SubPage(
    title: 'Profile',
    centered: true,
    child: ListView(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 30),
      children: [
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: brandGradient,
                ),
                child: OurlyAvatar(uid: uid, radius: 48),
              ),
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  padding: EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: brandGradient,
                  ),
                  child: Icon(
                    Icons.favorite_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 14),
        // "Me & Partner" title.
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(uid)
              .snapshots(),
          builder: (_, me) => _PartnerBuilder(
            coupleId: coupleId,
            uid: uid,
            builder: (_, partner) => Text(
              '${(me.data?.data()?['name'] as String?) ?? 'You'} & $partner',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: ink,
              ),
            ),
          ),
        ),
        SizedBox(height: 4),
        if (FirebaseAuth.instance.currentUser?.email != null)
          Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              FirebaseAuth.instance.currentUser!.email!,
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 13),
            ),
          ),
        // Both partners observe the same editable relationship anniversary.
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('couples')
              .doc(coupleId)
              .snapshots(),
          builder: (_, snap) {
            final since = OurlyRelationship.startDay(snap.data?.data());
            return Column(
              children: [
                Text(
                  since == null
                      ? 'Set your anniversary in Edit Profile'
                      : 'Together since ${_shortDate(since)} ♥',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 13),
                ),
                SizedBox(height: 20),
                Row(
                  children: [
                    _stat(
                      Icons.favorite_rounded,
                      pink,
                      'Days Together',
                      OurlyDaysTogether(
                        since: since,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: ink,
                        ),
                      ),
                    ),
                    SizedBox(width: 12),
                    _stat(
                      Icons.photo_library_rounded,
                      sky,
                      'Photos',
                      _count('memories', photosOnly: true),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        SizedBox(height: 12),
        Row(
          children: [
            _stat(Icons.sticky_note_2_rounded, mint, 'Notes', _count('notes')),
            SizedBox(width: 12),
            _stat(Icons.calendar_month_rounded, pink, 'Plans', _count('plans')),
          ],
        ),
        SizedBox(height: 20),
        _MenuCard(
          children: [
            _MenuRow(
              icon: Icons.edit_outlined,
              title: 'Edit Profile',
              color: ink,
              onTap: () => _editName(context, uid),
            ),
            _MenuRow(
              icon: Icons.settings_outlined,
              title: 'App Settings',
              color: ink,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => _SettingsPage(uid: uid)),
              ),
            ),
            _MenuRow(
              icon: Icons.notifications_none_rounded,
              title: 'Notifications',
              color: ink,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => _NotificationsPage()),
              ),
            ),
            _MenuRow(
              icon: Icons.wb_sunny_outlined,
              title: 'Theme',
              color: sun,
              value: _themeLabel(),
              onTap: () => _chooseTheme(context),
            ),
          ],
        ),
        SizedBox(height: 14),
        // Invite code for the partner (unchanged behavior).
        _MenuCard(
          children: [
            _MenuRow(
              icon: Icons.key_rounded,
              title: 'Invite your partner',
              subtitle: 'Share this code privately',
              color: lilac,
              onTap: () => _copyInvite(context, coupleId),
              trailing: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: FirebaseFirestore.instance
                    .collection('couples')
                    .doc(coupleId)
                    .get(),
                builder: (_, snap) => SelectableText(
                  snap.data?.data()?['inviteCode'] as String? ?? 'Loading...',
                  style: TextStyle(fontWeight: FontWeight.w800, color: ink),
                ),
              ),
            ),
            _MenuRow(
              icon: Icons.lock_outline_rounded,
              title: 'Private shared space',
              subtitle: 'Only paired accounts have access',
            ),
          ],
        ),
        SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: () async {
            await OurlyNotifications.instance.unregisterForUser(uid);
            await FirebaseAuth.instance.signOut();
            if (context.mounted)
              Navigator.of(context).popUntil((r) => r.isFirst);
          },
          style: OutlinedButton.styleFrom(
            minimumSize: Size.fromHeight(50),
            side: BorderSide(color: pink),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(26),
            ),
          ),
          icon: Icon(Icons.logout_rounded, color: pink),
          label: OurlyText(
            'Sign out',
            style: TextStyle(color: pink, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
}

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({required this.uid});
  final String uid;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OurlyPreferences.instance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final google =
        user?.providerData.any((p) => p.providerId == 'google.com') ?? false;
    return _SubPage(
      title: 'Settings',
      child: ListView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 30),
        children: [
          _SectionTitle('Account'),
          _MenuCard(
            children: [
              _MenuRow(
                icon: Icons.person_outline_rounded,
                title: 'Profile Information',
                color: ink,
                onTap: () => _editName(context, uid),
              ),
              _MenuRow(
                icon: Icons.lock_outline_rounded,
                title: 'Change Password',
                color: ink,
                onTap: () async {
                  final email = user?.email;
                  if (email == null) return;
                  try {
                    await FirebaseAuth.instance.sendPasswordResetEmail(
                      email: email,
                    );
                    if (context.mounted)
                      _toast(context, 'Password reset email sent ♡');
                  } catch (e) {
                    if (context.mounted) _toast(context, '$e');
                  }
                },
              ),
              _MenuRow(
                icon: Icons.account_circle_outlined,
                title: 'Connected Account',
                subtitle: google
                    ? 'Google (Connected)'
                    : (user?.email ?? 'Email'),
                color: sky,
                onTap: () => _accountDetails(context),
              ),
            ],
          ),
          _SectionTitle('App'),
          _MenuCard(
            children: [
              _MenuRow(
                icon: Icons.notifications_none_rounded,
                title: 'Notifications',
                color: ink,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => _NotificationsPage()),
                ),
              ),
              _MenuRow(
                icon: Icons.wb_sunny_outlined,
                title: 'Theme',
                color: ink,
                value: _themeLabel(),
                onTap: () => _chooseTheme(context),
              ),
              _MenuRow(
                icon: Icons.language_rounded,
                title: 'App Language',
                color: ink,
                value: OurlyPreferences.instance.language == 'fil'
                    ? 'Filipino'
                    : 'English',
                onTap: () => _chooseLanguage(context),
              ),
            ],
          ),
          _SectionTitle('Data'),
          _MenuCard(
            children: [
              _MenuRow(
                icon: Icons.file_download_outlined,
                title: 'Export Data',
                color: ink,
                onTap: () =>
                    _runAction(context, () => OurlyAccount.exportData(uid)),
              ),
              _MenuRow(
                icon: Icons.delete_outline_rounded,
                title: 'Delete Account',
                color: Colors.redAccent,
                onTap: () => _deleteAccount(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NotificationsPage extends StatefulWidget {
  const _NotificationsPage();
  @override
  State<_NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<_NotificationsPage> {
  Widget _row(IconData icon, Color color, String name) => _MenuRow(
    icon: icon,
    title: name,
    color: color,
    trailing: Switch(
      value: OurlyPreferences.instance.enabled(name),
      onChanged: (value) async {
        setState(() {});
        try {
          await OurlyNotifications.instance.setPreference(name, value);
        } catch (_) {
          if (mounted)
            _toast(
              context,
              'Preference saved on this device. It will sync when you reconnect.',
            );
        }
        if (mounted) setState(() {});
      },
    ),
  );

  @override
  Widget build(BuildContext context) => _SubPage(
    title: 'Notifications',
    child: ListView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 30),
      children: [
        _SectionTitle('Messages'),
        _MenuCard(
          children: [
            _row(Icons.favorite_rounded, pink, 'New Messages'),
            _row(Icons.chat_bubble_rounded, sky, 'Message Previews'),
          ],
        ),
        _SectionTitle('Plans'),
        _MenuCard(
          children: [
            _row(Icons.calendar_month_rounded, sky, 'Plan Reminders'),
            _row(Icons.school_rounded, peach, 'Class Reminders'),
          ],
        ),
        _SectionTitle('Notes'),
        _MenuCard(
          children: [_row(Icons.sticky_note_2_rounded, mint, 'Note Alerts')],
        ),
        _SectionTitle('Memories'),
        _MenuCard(
          children: [
            _row(Icons.photo_library_rounded, lilac, 'Shared Memories'),
          ],
        ),
        _SectionTitle('General'),
        _MenuCard(
          children: [_row(Icons.system_update_rounded, sky, 'App Updates')],
        ),
      ],
    ),
  );
}
