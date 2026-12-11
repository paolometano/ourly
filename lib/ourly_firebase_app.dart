// =============================================================================
// ourly_firebase_app.dart
// Purpose: Complete Ourly couples app (Flutter + Firebase) UI and logic.
// Screens: Splash, Welcome, Login, Home, Chat, Plans, Notes, Memories,
//          Add/Edit Memory, Profile, Settings, Notifications.
// =============================================================================
import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'services/ourly_notifications.dart';
import 'services/ourly_location.dart';
import 'services/ourly_home_locations.dart';
import 'widgets/home_content_previews.dart';
import 'widgets/ourly_live_map_page.dart';
import 'widgets/ourly_avatar.dart';
import 'widgets/ourly_profile_editor.dart';
import 'widgets/ourly_memory_photo_viewer.dart';
import 'widgets/ourly_chat_navigation.dart';
import 'widgets/ourly_swipe_reply.dart';
import 'widgets/ourly_days_together.dart';

import 'widgets/ourly_anniversary_setup.dart';
import 'widgets/ourly_app_lock.dart';
import 'widgets/ourly_home_greeting_section.dart';
import 'widgets/ourly_home_anniversary.dart';
import 'widgets/ourly_home_distance.dart';
import 'widgets/ourly_home_map_page.dart';
import 'widgets/ourly_update_gate.dart';
import 'widgets/ourly_media_message.dart';
import 'widgets/ourly_link_text.dart';
import 'widgets/ourly_voice_recorder.dart';
import 'widgets/ourly_watch_together_page.dart';
import 'widgets/ourly_couple_activities_page.dart';
import 'widgets/ourly_streak_card.dart';
import 'pages/ourly_streak_page.dart';
import 'services/ourly_account.dart';
import 'services/ourly_app_lock.dart';
import 'services/ourly_media.dart';
import 'services/ourly_preferences.dart';
import 'services/ourly_smart_reminders.dart';
import 'services/ourly_relationship.dart';
import 'services/ourly_chat.dart';
import 'services/ourly_chat_outbox.dart';
import 'services/ourly_updates.dart';
import 'services/ourly_unread_badges.dart';
import 'services/ourly_streak_service.dart';
import 'services/ourly_typing.dart';

part 'widgets/ourly_chat_inbox.dart';

// ---------------------------------------------------------------------------
// Design tokens
// ---------------------------------------------------------------------------
Color get pink => OurlyPreferences.instance.chatAccentColor;
Color get ink => OurlyPreferences.instance.appTextColor;
Color get muted => OurlyPreferences.instance.appMutedColor;
Color get cream => OurlyPreferences.instance.appBackgroundColor;
Color get cardSurface => OurlyPreferences.instance.appSurfaceColor;
Color get sentSurface => OurlyPreferences.instance.chatSentBubbleColor;
Color get lilac => OurlyPreferences.instance.chatAccentColor;
const peach = Color(0xFFFF9A6B);
const mint = Color(0xFF4CC38A);
const sun = Color(0xFFF5B83D);
const sky = Color(0xFF5B8DEF);
LinearGradient get brandGradient => LinearGradient(
  colors: [
    Color.lerp(OurlyPreferences.instance.chatAccentColor, Colors.white, .32)!,
    OurlyPreferences.instance.chatAccentColor,
  ],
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

void _recordStreakInteraction({
  required String coupleId,
  required String uid,
  required String kind,
  required String sourceId,
}) {
  unawaited(
    OurlyStreakService.instance
        .recordInteraction(
          coupleId: coupleId,
          uid: uid,
          kind: kind,
          sourceId: sourceId,
        )
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint(
            '[OurlyStreak] activity persistence failed '
            'kind=$kind code=${error is FirebaseException ? error.code : error.runtimeType}',
          );
        }),
  );
}

// ---------------------------------------------------------------------------
// App root
// ---------------------------------------------------------------------------
final ourlySharedDraft = ValueNotifier<String?>(null);

class OurlyApp extends StatelessWidget {
  const OurlyApp({super.key, this.updateService});
  final OurlyUpdateService? updateService;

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
      home: OurlyAppLockGate(
        child: OurlyUpdateGate(service: updateService, child: const _Root()),
      ),
    ),
  );

  ThemeData _theme(bool dark) {
    final preferences = OurlyPreferences.instance;
    final surface = preferences.surfaceFor(dark);
    final primary = preferences.chatAccentColor;
    final background = preferences.backgroundFor(dark);
    final onSurface = preferences.textFor(dark);
    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        primary: primary,
        onPrimary: Colors.white,
        secondary: primary,
        brightness: dark ? Brightness.dark : Brightness.light,
        surface: surface,
        onSurface: onSurface,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: onSurface,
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
          borderSide: BorderSide(color: primary.withValues(alpha: .22)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: primary.withValues(alpha: .22)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: primary, width: 1.4),
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      textTheme: ThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
      ).textTheme.apply(bodyColor: onSurface, displayColor: onSurface),
      iconTheme: IconThemeData(color: primary),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: primary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          side: BorderSide(color: primary.withValues(alpha: .55)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: Colors.white,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
      ),
      dialogTheme: DialogThemeData(backgroundColor: surface),
      sliderTheme: SliderThemeData(
        activeTrackColor: primary,
        thumbColor: primary,
        inactiveTrackColor: primary.withValues(alpha: .24),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: primary.withValues(alpha: .2),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: .15),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? primary
                : preferences.mutedFor(dark),
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected)
                ? primary
                : preferences.mutedFor(dark),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (state) => state.contains(WidgetState.selected)
              ? primary
              : preferences.mutedFor(dark),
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
    this.completed = false,
    this.onTap,
  });
  final String title, subtitle;
  final String? category;
  final String? trailing;
  final bool completed;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final (icon, color) = _catStyle(category);
    return Container(
      margin: EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: completed ? cardSurface.withValues(alpha: .62) : cardSurface,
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
                          color: completed ? muted : ink,
                          decoration: completed
                              ? TextDecoration.lineThrough
                              : null,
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
                if (completed)
                  Icon(Icons.check_circle_rounded, color: muted, size: 19)
                else if (trailing != null)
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
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw Exception('Sign in again to share an invitation.');
    final code = await OurlyAccount.ensureInvite(coupleId, uid);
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
      OurlyAppLock.instance.beginExternalAuthentication();
      try {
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
      } finally {
        OurlyAppLock.instance.endExternalAuthentication();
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
    await OurlyForegroundLocationSharing.stopForUser(user.uid);
    await OurlyHomeLocations.disableGeofence();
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
        OurlyAppLock.instance.beginExternalAuthentication();
        try {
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
        } finally {
          OurlyAppLock.instance.endExternalAuthentication();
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
              : _AnniversaryGate(
                  key: ValueKey(coupleId),
                  uid: widget.uid,
                  coupleId: coupleId,
                );
        },
      );
}

class _AnniversaryGate extends StatefulWidget {
  const _AnniversaryGate({
    super.key,
    required this.uid,
    required this.coupleId,
  });
  final String uid, coupleId;
  @override
  State<_AnniversaryGate> createState() => _AnniversaryGateState();
}

class _AnniversaryGateState extends State<_AnniversaryGate> {
  late final _couple = FirebaseFirestore.instance
      .collection('couples')
      .doc(widget.coupleId)
      .snapshots();
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _couple,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return _ErrorView(message: '${snapshot.error}');
          if (!snapshot.hasData) return _Loading();
          final data = snapshot.data!.data();
          if ((data?['memberIds'] as List? ?? []).length == 2 &&
              OurlyRelationship.startDay(data) == null) {
            return OurlyAnniversarySetup(
              uid: widget.uid,
              coupleId: widget.coupleId,
            );
          }
          return _HomeShell(
            key: ValueKey(widget.coupleId),
            uid: widget.uid,
            coupleId: widget.coupleId,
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
      await OurlyAccount.createCouple(widget.uid);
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
            await OurlyForegroundLocationSharing.stopForUser(widget.uid);
            await OurlyHomeLocations.disableGeofence();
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
  int _notificationChat = 0;
  final _shareChannel = const MethodChannel('ourly/share');
  @override
  void initState() {
    super.initState();
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText' && call.arguments is String) {
        _receiveSharedText(call.arguments as String);
      }
    });
    unawaited(_loadInitialSharedText());
    OurlyNotifications.instance.selectedTab.addListener(_onNotificationTab);
    OurlyNotifications.instance.distanceRequested.addListener(
      _onDistanceRequested,
    );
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
        unawaited(
          OurlyUnreadBadges.instance.start(
            uid: widget.uid,
            coupleId: widget.coupleId,
          ),
        );
        OurlyNotifications.instance.registerForUser(widget.uid);
      }
    });
  }

  Future<void> _loadInitialSharedText() async {
    try {
      final text = await _shareChannel.invokeMethod<String>(
        'getInitialSharedText',
      );
      if (text != null) _receiveSharedText(text);
    } on MissingPluginException {
      // Share intents are Android-only; other Flutter targets keep normal startup.
    }
  }

  void _receiveSharedText(String text) {
    if (!mounted || text.trim().isEmpty) return;
    ourlySharedDraft.value = text.trim();
    setState(() {
      tab = 1;
      _notificationChat++;
    });
  }

  void _selectTab(int next, {bool openConversation = false}) {
    if (next < 0 || next >= 5) return;
    setState(() {
      tab = next;
      if (next == 1 && openConversation) _notificationChat++;
    });
    final type = notificationTypeForTab(next);
    if (type != null) {
      unawaited(
        OurlyNotifications.instance.markNotificationsReadForType(
          widget.uid,
          type,
        ),
      );
    }
  }

  void _onNotificationTab() {
    final next = OurlyNotifications.instance.selectedTab.value;
    if (mounted && next != null && next >= 0 && next < 5) {
      OurlyNotifications.instance.selectedTab.value = null;
      _selectTab(next, openConversation: next == 1);
    }
  }

  void _onDistanceRequested() {
    if (!mounted) return;
    final request = OurlyNotifications.instance.distanceRequested.value;
    if (request <= 0) return;
    OurlyNotifications.instance.distanceRequested.value = 0;
    _selectTab(0);
    unawaited(_openHomeMapFromNotification());
  }

  Future<void> _openHomeMapFromNotification() async {
    String? partnerUid;
    try {
      final data =
          (await FirebaseFirestore.instance
                  .collection('couples')
                  .doc(widget.coupleId)
                  .get())
              .data();
      final members = (data?['memberIds'] as List?)
          ?.whereType<String>()
          .where((id) => id != widget.uid)
          .toList();
      partnerUid = members?.isEmpty == false ? members!.first : null;
    } catch (_) {
      // The map can still open and show the available pin if the couple
      // document is temporarily unavailable.
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OurlyHomeMapPage(
          uid: widget.uid,
          coupleId: widget.coupleId,
          partnerUid: partnerUid,
        ),
      ),
    );
  }

  @override
  void dispose() {
    OurlyNotifications.instance.selectedTab.removeListener(_onNotificationTab);
    OurlyNotifications.instance.distanceRequested.removeListener(
      _onDistanceRequested,
    );
    _shareChannel.setMethodCallHandler(null);
    unawaited(OurlyUnreadBadges.instance.stop());
    super.dispose();
  }

  String? _badgeKind(int index) => switch (index) {
    1 => 'chat',
    2 => 'plans',
    3 => 'notes',
    4 => 'memories',
    _ => null,
  };

  Widget _destinationIcon(int index, bool selected) {
    final icon = Icon(
      selected ? filled[index] : outline[index],
      size: 26,
      color: selected ? pink : const Color(0xFF9B8F99),
    );
    final kind = _badgeKind(index);
    if (kind == null) return icon;
    return ValueListenableBuilder<OurlyUnreadCounts>(
      valueListenable: OurlyUnreadBadges.instance.counts,
      builder: (_, counts, _) {
        final count = counts.forKind(kind);
        if (count == 0) return icon;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            icon,
            Positioned(
              top: -8,
              right: -18,
              child: Container(
                constraints: const BoxConstraints(minWidth: 18),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cardSurface, width: 1.5),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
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
          onNavigate: (i) {
            _selectTab(i);
          },
        ),
        _ChatInbox(
          uid: widget.uid,
          coupleId: widget.coupleId,
          openConversation: _notificationChat,
          onBack: () => setState(() => tab = 0),
        ),
        _PlansPage(
          coupleId: widget.coupleId,
          uid: widget.uid,
          active: tab == 2,
        ),
        _NotesPage(
          coupleId: widget.coupleId,
          uid: widget.uid,
          active: tab == 3,
        ),
        _MemoriesPage(
          coupleId: widget.coupleId,
          uid: widget.uid,
          active: tab == 4,
        ),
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
                  onTap: () {
                    _selectTab(i);
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _destinationIcon(i, on),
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
              const Spacer(),
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('couples')
                    .doc(coupleId)
                    .snapshots(),
                builder: (context, couple) {
                  final partnerUid =
                      (couple.data?.data()?['memberIds'] as List?)
                          ?.whereType<String>()
                          .where((memberUid) => memberUid != uid)
                          .firstOrNull;
                  return OurlyStreakBadge(
                    coupleId: coupleId,
                    partnerUid: partnerUid,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OurlyStreakPage(
                          uid: uid,
                          coupleId: coupleId,
                          partnerUid: partnerUid,
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 9),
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
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('couples')
                .doc(coupleId)
                .snapshots(),
            builder: (_, couple) =>
                StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('users')
                      .doc(uid)
                      .snapshots(),
                  builder: (_, user) {
                    final full = (user.data?.data()?['name'] as String?) ?? '';
                    final first = full.trim().isEmpty
                        ? ''
                        : ', ${full.trim().split(' ').first}';
                    final members =
                        (couple.data?.data()?['memberIds'] as List?)
                            ?.whereType<String>()
                            .where((memberUid) => memberUid != uid)
                            .toList() ??
                        const <String>[];
                    final partnerUid = members.isEmpty ? null : members.first;
                    void openHomeMap() => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OurlyHomeMapPage(
                          uid: uid,
                          coupleId: coupleId,
                          partnerUid: partnerUid,
                        ),
                      ),
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OurlyHomeGreetingSection(
                          greeting: _greeting(),
                          name: first,
                          since: OurlyRelationship.startDay(
                            couple.data?.data(),
                          ),
                          darkMode: OurlyPreferences.instance.isDark,
                          textColor: ink,
                          userAvatar: OurlyAvatar(uid: uid, radius: 30),
                          partnerAvatar: OurlyPartnerAvatar(
                            uid: uid,
                            coupleId: coupleId,
                            radius: 30,
                          ),
                          onActivities: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => OurlyCoupleActivitiesPage(
                                uid: uid,
                                coupleId: coupleId,
                              ),
                            ),
                          ),
                          showAnniversary: false,
                        ),
                        const SizedBox(height: 12),
                        Builder(
                          builder: (context) {
                            void activities() => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OurlyCoupleActivitiesPage(
                                  uid: uid,
                                  coupleId: coupleId,
                                ),
                              ),
                            );
                            return OurlyHomeMetricPair(
                              daysTogether: OurlyHomeAnniversary(
                                since: OurlyRelationship.startDay(
                                  couple.data?.data(),
                                ),
                                darkMode: OurlyPreferences.instance.isDark,
                              ),
                              nextMonthsary: OurlyNextCelebrationCard(
                                uid: uid,
                                coupleId: coupleId,
                                onTap: activities,
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        OurlyHomeLocationsCard(
                          uid: uid,
                          coupleId: coupleId,
                          partnerUid: partnerUid,
                          onTap: openHomeMap,
                        ),
                        const SizedBox(height: 12),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: OurlyHomeDistanceSection(
                              uid: uid,
                              coupleId: coupleId,
                              partnerUid: partnerUid,
                              onOpenHomeMap: openHomeMap,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
          ),
          SizedBox(height: 26),
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      OurlyWatchTogetherPage(uid: uid, coupleId: coupleId),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(Icons.ondemand_video_rounded, color: pink),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Watch Together',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text('Share a YouTube room with your partner'),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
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
enum _PendingMediaStatus { uploading, failed }

class _PendingMediaMessage {
  _PendingMediaMessage({
    required this.id,
    required this.file,
    required this.type,
    required this.caption,
    required this.reply,
    this.mediaKind,
  });

  final String id;
  final XFile file;
  final String type;
  final String? mediaKind;
  final String caption;
  final Map<String, dynamic>? reply;
  _PendingMediaStatus status = _PendingMediaStatus.uploading;
}

class _ChatPage extends StatefulWidget {
  const _ChatPage({
    required this.uid,
    required this.coupleId,
    required this.onBack,
    required this.active,
    required this.onDeliveryFailure,
  });
  final String uid, coupleId;
  final bool active;
  final VoidCallback onBack;
  final ValueChanged<String?> onDeliveryFailure;
  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> with WidgetsBindingObserver {
  final controller = TextEditingController();
  final _composerFocus = FocusNode();
  final _connectivity = Connectivity();
  bool _choosingMedia = false;
  bool _savingText = false;
  bool _outboxLoaded = false,
      _networkAvailable = false,
      _flushingOutbox = false,
      _showJumpToLatest = false;
  final _sendingQueuedIds = <String>{};
  List<QueuedChatMessage> _outboxMessages = [];
  final List<_PendingMediaMessage> _pendingMedia = [];
  final _keyboardContentIds = <String>{};
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Map<String, dynamic>? _reply;
  final _scroll = ScrollController();
  final _messageKeys = <String, GlobalKey>{};
  final _pages = <List<QueryDocumentSnapshot<Map<String, dynamic>>>>[];
  final _subscriptions =
      <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];
  late final Query<Map<String, dynamic>> _pins = _col(
    widget.coupleId,
    'pins',
  ).orderBy('pinnedAt', descending: true).limit(OurlyChat.maxPinnedMessages);
  late final CollectionReference<Map<String, dynamic>> _savedMessages = _col(
    widget.coupleId,
    'savedMessages',
  ).doc(widget.uid).collection('messages');
  late final CollectionReference<Map<String, dynamic>> _hiddenMessages = _col(
    widget.coupleId,
    'hiddenMessages',
  ).doc(widget.uid).collection('messages');
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _pinsSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _savedMessagesSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _hiddenMessagesSubscription;
  final _pinnedMessageIds = <String>{};
  final _savedMessageIds = <String>{};
  final _hiddenMessageIds = <String>{};
  final _replyMessageStreams =
      <String, Stream<DocumentSnapshot<Map<String, dynamic>>>>{};
  final _savingImageIds = <String>{};
  bool _hiddenMessagesReady = false;
  Object? _hiddenMessagesError;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _partnerReadSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _partnerTypingSubscription;
  Timer? _typingHeartbeatTimer;
  Timer? _typingStopTimer;
  Timer? _partnerTypingExpiryTimer;
  DateTime? _lastTypingWrite;
  bool _selfTyping = false;
  bool _partnerTyping = false;
  bool _typingWriteInFlight = false;
  bool _typingStopPending = false;
  DocumentSnapshot<Map<String, dynamic>>? _oldest;
  bool _loading = true, _loadingOlder = false, _hasMore = true;
  Object? _historyError;
  Timestamp? _lastRead;
  String? _lastReadMessageId;
  String? _partnerUid, _partnerReadUid, _partnerReadMessageId;
  Timestamp? _partnerReadAt;

  Query<Map<String, dynamic>> get _history => _col(widget.coupleId, 'messages')
      .orderBy('createdAt', descending: true)
      .orderBy(FieldPath.documentId, descending: true);

  @override
  void initState() {
    super.initState();
    final sharedDraft = ourlySharedDraft.value;
    if (sharedDraft != null && sharedDraft.isNotEmpty) {
      controller.text = sharedDraft;
      ourlySharedDraft.value = null;
    }
    WidgetsBinding.instance.addObserver(this);
    controller.addListener(_onComposerChanged);
    _composerFocus.addListener(_onComposerFocusChanged);
    unawaited(
      OurlyPreferences.instance.loadChatAppearance(widget.uid, widget.coupleId),
    );
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      (results) {
        _networkAvailable = results.any(
          (result) => result != ConnectivityResult.none,
        );
        if (_networkAvailable) unawaited(_flushOutbox());
        if (mounted) setState(() {});
      },
      onError: (Object error) {
        debugPrint('Ourly network status updates failed: $error');
      },
    );
    unawaited(_loadOutbox());
    OurlyNotifications.instance.setActiveChat(
      widget.active ? widget.coupleId : null,
      atLatest: true,
    );
    _pinsSubscription = _pins.snapshots().listen(
      (snapshot) {
        if (!mounted) return;
        setState(() {
          _pinnedMessageIds
            ..clear()
            ..addAll(snapshot.docs.map((doc) => doc.id));
        });
      },
      onError: (Object error) =>
          debugPrint('Ourly pinned message updates failed: $error'),
    );
    _savedMessagesSubscription = _savedMessages.snapshots().listen(
      (snapshot) {
        if (!mounted) return;
        setState(() {
          _savedMessageIds
            ..clear()
            ..addAll(snapshot.docs.map((doc) => doc.id));
        });
      },
      onError: (Object error) =>
          debugPrint('Ourly saved message updates failed: $error'),
    );
    _hiddenMessagesSubscription = _hiddenMessages
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            if (!mounted) return;
            setState(() {
              _hiddenMessageIds
                ..clear()
                ..addAll(snapshot.docs.map((doc) => doc.id));
              _hiddenMessagesReady =
                  _hiddenMessagesReady || !snapshot.metadata.isFromCache;
              _hiddenMessagesError = null;
            });
          },
          onError: (Object error) {
            debugPrint('Ourly hidden message updates failed: $error');
            if (!mounted) return;
            setState(() => _hiddenMessagesError = error);
          },
        );
    _scroll.addListener(_onChatScroll);
    unawaited(_watchPartnerRead());
    _loadInitial();
  }

  Future<void> _watchPartnerRead() async {
    try {
      final couple = await FirebaseFirestore.instance
          .collection('couples')
          .doc(widget.coupleId)
          .get();
      if (!mounted) return;
      final members =
          (couple.data()?['memberIds'] as List?)?.whereType<String>() ??
          const <String>[];
      final partnerUid = OurlyChat.partnerUid(members, widget.uid);
      if (partnerUid == null) return;
      _partnerUid = partnerUid;
      _partnerTypingSubscription = _col(widget.coupleId, 'typing')
          .doc(partnerUid)
          .snapshots()
          .listen(
            _onPartnerTyping,
            onError: (Object error) {
              debugPrint('Ourly partner typing updates failed: $error');
              _setPartnerTyping(false);
            },
          );
      _partnerReadSubscription = _col(widget.coupleId, 'reads')
          .doc(partnerUid)
          .snapshots()
          .listen(
            (snapshot) {
              if (!mounted) return;
              final data = snapshot.data();
              setState(() {
                _partnerReadUid = snapshot.exists ? snapshot.id : null;
                final messageId = data?['messageId'];
                final readAt = data?['readAt'];
                _partnerReadMessageId = messageId is String ? messageId : null;
                _partnerReadAt = readAt is Timestamp ? readAt : null;
              });
            },
            onError: (Object error) {
              debugPrint('Ourly partner read receipt updates failed: $error');
              if (mounted) {
                setState(() {
                  _partnerReadUid = null;
                  _partnerReadMessageId = null;
                  _partnerReadAt = null;
                });
              }
            },
          );
    } catch (error) {
      debugPrint('Ourly partner read receipt setup failed: $error');
    }
  }

  void _onPartnerTyping(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final data = snapshot.data();
    final updatedAt = data?['updatedAt'];
    final isTyping =
        snapshot.exists &&
        OurlyTyping.isActive(data: data, partnerUid: _partnerUid ?? '');
    _partnerTypingExpiryTimer?.cancel();
    if (!isTyping) {
      _setPartnerTyping(false);
      return;
    }
    if (updatedAt is! Timestamp) {
      _setPartnerTyping(false);
      return;
    }
    final remaining = OurlyTyping.remaining(updatedAt: updatedAt);
    if (remaining == null) {
      _setPartnerTyping(false);
      return;
    }
    _setPartnerTyping(true);
    _partnerTypingExpiryTimer = Timer(remaining, () {
      if (mounted) _setPartnerTyping(false);
    });
  }

  void _setPartnerTyping(bool value) {
    if (!mounted || _partnerTyping == value) return;
    setState(() => _partnerTyping = value);
  }

  void _onComposerChanged() {
    if (!_composerFocus.hasFocus || controller.text.trim().isEmpty) {
      unawaited(_stopTyping());
      return;
    }
    _typingStopTimer?.cancel();
    _typingStopTimer = Timer(const Duration(seconds: 5), _stopTyping);
    if (!_selfTyping) {
      unawaited(_writeTyping(true));
      return;
    }
    _typingHeartbeatTimer ??= Timer.periodic(
      OurlyTyping.heartbeat,
      (_) => unawaited(_writeTyping(true)),
    );
  }

  void _onComposerFocusChanged() {
    if (!_composerFocus.hasFocus) {
      unawaited(_stopTyping());
    } else if (controller.text.trim().isNotEmpty) {
      _onComposerChanged();
    }
  }

  Future<void> _writeTyping(bool isTyping) async {
    if (_typingWriteInFlight) {
      if (!isTyping) {
        _selfTyping = false;
        _typingStopPending = true;
      }
      return;
    }
    if (isTyping &&
        (_lastTypingWrite == null ||
            DateTime.now().difference(_lastTypingWrite!) >=
                const Duration(seconds: 2))) {
      _selfTyping = true;
    } else if (isTyping) {
      return;
    } else if (!_selfTyping) {
      return;
    }
    if (!isTyping) _selfTyping = false;
    _typingWriteInFlight = true;
    try {
      await _col(widget.coupleId, 'typing')
          .doc(widget.uid)
          .set(
            OurlyTyping.document(
              uid: widget.uid,
              isTyping: isTyping,
              updatedAt: FieldValue.serverTimestamp(),
            ),
          );
      _lastTypingWrite = DateTime.now();
    } catch (error) {
      debugPrint('Ourly typing state update failed: $error');
    } finally {
      _typingWriteInFlight = false;
      if (_typingStopPending) {
        _typingStopPending = false;
        unawaited(_writeTyping(false));
      }
    }
  }

  Future<void> _stopTyping() async {
    _typingStopTimer?.cancel();
    _typingStopTimer = null;
    _typingHeartbeatTimer?.cancel();
    _typingHeartbeatTimer = null;
    _lastTypingWrite = null;
    await _writeTyping(false);
  }

  void _onChatScroll() {
    final showJump = _scroll.hasClients && _scroll.offset > 120;
    if (showJump != _showJumpToLatest && mounted) {
      setState(() => _showJumpToLatest = showJump);
    }
    OurlyNotifications.instance.setActiveChat(
      widget.active ? widget.coupleId : null,
      atLatest: !_scroll.hasClients || _scroll.offset < 80,
    );
    if (_scroll.hasClients && _scroll.offset < 80 && _pages.isNotEmpty) {
      unawaited(_markRead(_pages.first));
    }
  }

  Future<void> _jumpToLatest() async {
    if (!_scroll.hasClients) return;
    await _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant _ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.coupleId != oldWidget.coupleId ||
        widget.active != oldWidget.active) {
      OurlyNotifications.instance.setActiveChat(
        widget.active ? widget.coupleId : null,
        atLatest: !_scroll.hasClients || _scroll.offset < 80,
      );
    }
    if (widget.active && !oldWidget.active && _pages.isNotEmpty) {
      unawaited(_markRead(_pages.first));
    } else if (!widget.active && oldWidget.active) {
      unawaited(_stopTyping());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_flushOutbox());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_stopTyping());
    }
    if (state == AppLifecycleState.resumed && _pages.isNotEmpty)
      _markRead(_pages.first);
  }

  Future<void> _loadInitial() async {
    try {
      final query = _history.limit(40);
      final first = await query.get(const GetOptions(source: Source.cache));
      if (!mounted) return;
      _oldest = first.docs.isEmpty ? null : first.docs.last;
      _hasMore = first.docs.length == 40;
      _pages.add(first.docs);
      setState(() {
        _loading = false;
        _historyError = null;
      });
      _subscriptions.add(
        query.snapshots(includeMetadataChanges: true).listen((snapshot) {
          if (!mounted) return;
          setState(() {
            _pages[0] = snapshot.docs;
            _oldest = snapshot.docs.isEmpty ? null : snapshot.docs.last;
            _hasMore = snapshot.docs.length == 40;
            _loading = false;
            _historyError = null;
          });
          _markRead(snapshot.docs);
        }, onError: _historyFailed),
      );
    } catch (error) {
      // A cache miss is not fatal: the live listener can populate from the
      // server when connectivity returns.
      if (!mounted) return;
      _pages.add([]);
      setState(() => _loading = false);
      _subscriptions.add(
        _history.limit(40).snapshots(includeMetadataChanges: true).listen((
          snapshot,
        ) {
          if (!mounted) return;
          setState(() {
            _pages[0] = snapshot.docs;
            _oldest = snapshot.docs.isEmpty ? null : snapshot.docs.last;
            _hasMore = snapshot.docs.length == 40;
            _historyError = null;
          });
          _markRead(snapshot.docs);
        }, onError: _historyFailed),
      );
    }
  }

  void _historyFailed(Object error) {
    if (mounted)
      setState(() {
        _historyError = error;
        _loading = false;
        _loadingOlder = false;
      });
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMore || _oldest == null) return;
    setState(() => _loadingOlder = true);
    try {
      final query = _history.startAfterDocument(_oldest!).limit(40);
      QuerySnapshot<Map<String, dynamic>> page;
      try {
        page = await query.get(const GetOptions(source: Source.cache));
        if (page.docs.isEmpty && _networkAvailable) {
          page = await query.get(const GetOptions(source: Source.server));
        }
      } catch (_) {
        page = await query.get();
      }
      if (!mounted) return;
      if (page.docs.isNotEmpty) {
        _oldest = page.docs.last;
        final index = _pages.length;
        _pages.add(page.docs);
        _subscriptions.add(
          query.snapshots().listen((snapshot) {
            if (mounted) setState(() => _pages[index] = snapshot.docs);
          }, onError: _historyFailed),
        );
      }
      setState(() {
        _loadingOlder = false;
        _hasMore = page.docs.length == 40;
      });
    } catch (error) {
      _historyFailed(error);
    }
  }

  Future<void> _markRead(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    if (!widget.active) return;
    if (_scroll.hasClients && _scroll.offset > 80) return;
    if (WidgetsBinding.instance.lifecycleState != null &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    if (docs.isEmpty || docs.first.metadata.hasPendingWrites) return;
    final latest = docs.first;
    final stamp = latest.data()['createdAt'];
    if (stamp is! Timestamp ||
        OurlyChat.readPositionIsAtOrAfter(
          readAt: _lastRead,
          readMessageId: _lastReadMessageId,
          messageAt: stamp,
          messageId: latest.id,
        ))
      return;
    unawaited(OurlyUnreadBadges.instance.markRead('chat'));
    _lastRead = stamp;
    _lastReadMessageId = latest.id;
    try {
      final ref = _col(widget.coupleId, 'reads').doc(widget.uid);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final previous = await tx.get(ref);
        final oldData = previous.data();
        final old = oldData?['readAt'];
        final oldMessageId = oldData?['messageId'];
        if (!OurlyChat.readPositionIsAtOrAfter(
          readAt: old is Timestamp ? old : null,
          readMessageId: oldMessageId is String ? oldMessageId : null,
          messageAt: stamp,
          messageId: latest.id,
        )) {
          tx.set(ref, {
            'messageId': latest.id,
            'readAt': stamp,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      });
      try {
        await OurlyNotifications.instance.dismissReadChatNotifications(
          uid: widget.uid,
          coupleId: widget.coupleId,
        );
      } catch (error) {
        debugPrint('Ourly read chat notification cleanup failed: $error');
      }
    } catch (error) {
      _lastRead = null;
      _lastReadMessageId = null;
      if (mounted)
        _toast(context, 'Unable to update read status. Reopen chat to retry.');
    }
  }

  Future<void> _replyTo(String id, Map<String, dynamic> data) async {
    try {
      final name = data['senderId'] == widget.uid
          ? FirebaseAuth.instance.currentUser?.displayName ?? 'You'
          : (await OurlyAccount.partner(widget.uid, widget.coupleId))?['name']
                    as String? ??
                'My Love';
      if (mounted) {
        setState(() => _reply = OurlyChat.reply(id, data, name));
        _composerFocus.requestFocus();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _reply = OurlyChat.reply(id, data, 'Partner'));
        _composerFocus.requestFocus();
      }
    }
  }

  Future<void> _actions(String id, Map<String, dynamic> data) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final box =
        _messageKeys[id]?.currentContext?.findRenderObject() as RenderBox?;
    final position = box?.localToGlobal(Offset.zero) ?? const Offset(16, 240);
    final media = MediaQuery.of(context);
    final top =
        (position.dy > 360
                ? position.dy - 380
                : position.dy + (box?.size.height ?? 0))
            .clamp(
              media.padding.top + 8,
              (media.size.height - media.padding.bottom - 400).clamp(
                media.padding.top + 8,
                double.infinity,
              ),
            );
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => Stack(
        children: [
          Positioned(
            left: 16,
            right: 16,
            top: top,
            child: Material(
              color: cardSurface,
              elevation: 8,
              borderRadius: BorderRadius.circular(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: OurlyChat.reactions
                          .map(
                            (emoji) => IconButton(
                              tooltip: 'React $emoji',
                              onPressed: () => Navigator.pop(ctx, emoji),
                              icon: Text(
                                emoji,
                                style: const TextStyle(fontSize: 28),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  ListTile(
                    leading: Icon(Icons.reply, color: pink),
                    title: const Text('Reply'),
                    onTap: () => Navigator.pop(ctx, 'reply'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.push_pin_outlined),
                    title: Text(
                      _pinnedMessageIds.contains(id)
                          ? 'Unpin message'
                          : 'Pin message',
                    ),
                    onTap: () => Navigator.pop(ctx, 'pin'),
                  ),
                  ListTile(
                    leading: Icon(
                      _savedMessageIds.contains(id)
                          ? Icons.bookmark
                          : Icons.bookmark_border,
                    ),
                    title: Text(
                      _savedMessageIds.contains(id)
                          ? 'Remove saved message'
                          : 'Save message',
                    ),
                    onTap: () => Navigator.pop(ctx, 'save'),
                  ),
                  if (data['type'] == 'image' &&
                      data['deletedForEveryone'] != true)
                    ListTile(
                      leading: const Icon(Icons.download_outlined),
                      title: const Text('Save image'),
                      onTap: () => Navigator.pop(ctx, 'saveImage'),
                    ),
                  if (data['senderId'] == widget.uid &&
                      data['deletedForEveryone'] != true)
                    ListTile(
                      leading: const Icon(Icons.delete_outline),
                      title: const Text('Delete for everyone'),
                      onTap: () => Navigator.pop(ctx, 'delete'),
                    ),
                  ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: const Text('Delete for me'),
                    onTap: () => Navigator.pop(ctx, 'deleteForMe'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.remove_circle_outline),
                    title: const Text('Remove my reaction'),
                    onTap: () => Navigator.pop(ctx, 'remove'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == 'reply') {
      await _replyTo(id, data);
      return;
    }
    if (selected == 'pin') {
      await _togglePin(id);
      return;
    }
    if (selected == 'save') {
      await _toggleSavedMessage(id);
      return;
    }
    if (selected == 'saveImage') {
      final url = data['mediaUrl'];
      if (url is String) await _saveChatImage(id, url);
      return;
    }
    if (selected == 'deleteForMe') {
      await _deleteMessageForMe(id);
      return;
    }
    if (selected == 'delete') {
      await _deleteMessage(id);
      return;
    }
    try {
      final ref = _col(widget.coupleId, 'messages').doc(id);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = await tx.get(ref);
        if (!current.exists) throw Exception('Message unavailable');
        final reactions = OurlyChat.updateReaction(
          current.data()?['reactions'] as Map?,
          widget.uid,
          selected == 'remove' ? null : selected,
        );
        tx.update(ref, {'reactions': reactions});
      });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to react: $error');
    }
  }

  Future<void> _jumpTo(String id) async {
    while (mounted &&
        !_pages.any((page) => page.any((doc) => doc.id == id)) &&
        _hasMore) {
      if (_loadingOlder) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      await _loadOlder();
      if (_historyError != null) return;
    }
    if (!mounted) return;
    final docs = _pages.expand((page) => page).toList();
    if (!docs.any((doc) => doc.id == id)) {
      _toast(context, 'Original message is unavailable.');
      return;
    }
    if (!_scroll.hasClients) return;
    // Build lazy children progressively only on an explicit quote tap.
    await _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
    while (mounted && _scroll.hasClients) {
      final target = _messageKeys[id]?.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 250),
          alignment: .5,
        );
        return;
      }
      final next = (_scroll.offset + 450).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (next <= _scroll.offset) break;
      await _scroll.animateTo(
        next,
        duration: const Duration(milliseconds: 80),
        curve: Curves.linear,
      );
    }
    if (mounted) _toast(context, 'Original message is unavailable.');
  }

  Future<void> _togglePin(String id) async {
    final messages = _col(widget.coupleId, 'messages');
    final pins = _col(widget.coupleId, 'pins');
    final pin = pins.doc(id);
    try {
      final currentPin = await pin.get(const GetOptions(source: Source.server));
      if (!currentPin.exists) {
        final currentPins = await pins
            .limit(OurlyChat.maxPinnedMessages)
            .get(const GetOptions(source: Source.server));
        if (!OurlyChat.canPin(currentPins.docs.length)) {
          throw StateError('You can pin up to 50 messages.');
        }
      }
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(pin);
        if (existing.exists) {
          transaction.delete(pin);
          return;
        }
        final message = await transaction.get(messages.doc(id));
        if (!message.exists) throw StateError('Message unavailable.');
        transaction.set(pin, {
          'messageId': id,
          'pinnedBy': widget.uid,
          'pinnedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to update pinned messages: $error');
    }
  }

  Future<void> _toggleSavedMessage(String id) async {
    final saved = _savedMessages.doc(id);
    final message = _col(widget.coupleId, 'messages').doc(id);
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(saved);
        if (existing.exists) {
          transaction.delete(saved);
          return;
        }
        final source = await transaction.get(message);
        if (!source.exists) throw StateError('Message unavailable.');
        transaction.set(saved, {
          'messageId': id,
          'savedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to save message: $error');
    }
  }

  Future<void> _deleteMessage(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete message for everyone?'),
        content: const Text(
          'This removes your message from both chats. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final message = _col(widget.coupleId, 'messages').doc(id);
    final pin = _col(widget.coupleId, 'pins').doc(id);
    final saved = _savedMessages.doc(id);
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final current = await transaction.get(message);
        final existingPin = await transaction.get(pin);
        final existingSaved = await transaction.get(saved);
        if (!current.exists || current.data()?['senderId'] != widget.uid) {
          throw StateError('Only your own available messages can be deleted.');
        }
        if (current.data()?['deletedForEveryone'] == true) {
          throw StateError('This message has already been deleted.');
        }
        transaction.update(message, {
          'text': '',
          'mediaUrl': FieldValue.delete(),
          'mediaPublicId': FieldValue.delete(),
          'deletedForEveryone': true,
          'deletedAt': FieldValue.serverTimestamp(),
        });
        if (existingPin.exists) transaction.delete(pin);
        if (existingSaved.exists) transaction.delete(saved);
      });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to delete message: $error');
    }
  }

  Future<void> _deleteMessageForMe(String id) async {
    try {
      await _hiddenMessages.doc(id).set({
        'messageId': id,
        'hiddenAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (mounted) _toast(context, 'Unable to delete message for you: $error');
    }
  }

  Future<void> _saveChatImage(String id, String rawUrl) async {
    if (_savingImageIds.contains(id)) return;
    if (!Platform.isAndroid) {
      _toast(context, 'Saving chat images is currently supported on Android.');
      return;
    }
    final uri = Uri.tryParse(rawUrl);
    final trustedCloudinary =
        uri != null &&
        uri.host == 'res.cloudinary.com' &&
        uri.pathSegments.length >= 4 &&
        uri.pathSegments[0] == 'b8nacntv' &&
        uri.pathSegments[2] == 'upload';
    final trustedFirebase =
        uri?.host == 'firebasestorage.googleapis.com' ||
        uri?.host == 'storage.googleapis.com';
    if (uri == null ||
        uri.scheme != 'https' ||
        !(trustedCloudinary || trustedFirebase)) {
      _toast(context, 'This image URL is not supported.');
      return;
    }
    setState(() => _savingImageIds.add(id));
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 45));
      final mimeType = response.headers['content-type']?.split(';').first;
      if (response.statusCode != 200 ||
          mimeType == null ||
          !mimeType.startsWith('image/') ||
          response.bodyBytes.isEmpty ||
          response.bodyBytes.length > 10 * 1024 * 1024) {
        throw StateError('The original image could not be downloaded.');
      }
      final extension = switch (mimeType) {
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
        _ => 'img',
      };
      final saved = await const MethodChannel('ourly/gallery')
          .invokeMethod<bool>('saveImage', {
            'bytes': response.bodyBytes,
            'fileName': 'Ourly_$id.$extension',
            'mimeType': mimeType,
          });
      if (saved != true) throw StateError('Android did not save the image.');
      if (mounted) _toast(context, 'Image saved to your gallery.');
    } catch (error) {
      if (mounted) _toast(context, 'Unable to save image: $error');
    } finally {
      if (mounted) setState(() => _savingImageIds.remove(id));
    }
  }

  Future<void> _openSavedMessages() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardSurface,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Icon(Icons.bookmark_border, color: pink),
                    const SizedBox(width: 10),
                    Text(
                      'Saved messages',
                      style: TextStyle(
                        color: ink,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _savedMessages
                      .orderBy('savedAt', descending: true)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('Unable to load saved messages.'),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.data!.docs.isEmpty) {
                      return const Center(
                        child: Text('Long-press a message to save it here.'),
                      );
                    }
                    return ListView.builder(
                      itemCount: snapshot.data!.docs.length,
                      itemBuilder: (context, index) {
                        final saved = snapshot.data!.docs[index];
                        final savedAt = saved.data()['savedAt'];
                        return ListTile(
                          leading: Icon(Icons.bookmark, color: pink),
                          title: const Text('Saved message'),
                          subtitle: Text(
                            savedAt is Timestamp
                                ? 'Saved ${_shortDate(savedAt.toDate())}'
                                : 'Saved message',
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove saved message',
                            onPressed: () =>
                                unawaited(_toggleSavedMessage(saved.id)),
                            icon: const Icon(Icons.close),
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            unawaited(_openSavedMessage(saved.id));
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSavedMessage(String id) async {
    try {
      final message = await _col(
        widget.coupleId,
        'messages',
      ).doc(id).get(const GetOptions(source: Source.server));
      if (!mounted) return;
      if (!message.exists) {
        _toast(context, 'This saved message is no longer available.');
        return;
      }
      await _jumpTo(id);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to open saved message: $error');
    }
  }

  Future<void> _openPins() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardSurface,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Icon(Icons.push_pin_outlined, color: pink),
                    const SizedBox(width: 10),
                    Text(
                      'Pinned messages',
                      style: TextStyle(
                        color: ink,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_pinnedMessageIds.length}/${OurlyChat.maxPinnedMessages}',
                      style: TextStyle(color: muted),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _pins.snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('Unable to load pinned messages.'),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.data!.docs.isEmpty) {
                      return const Center(
                        child: Text('Pin a message to find it here.'),
                      );
                    }
                    return ListView.builder(
                      itemCount: snapshot.data!.docs.length,
                      itemBuilder: (context, index) {
                        final pin = snapshot.data!.docs[index];
                        final pinnedAt = pin.data()['pinnedAt'];
                        return ListTile(
                          leading: Icon(Icons.push_pin, color: pink),
                          title: const Text('Pinned message'),
                          subtitle: Text(
                            '${pinnedAt is Timestamp ? 'Pinned ${_shortDate(pinnedAt.toDate())}' : 'Pinned'} · ${pin.data()['pinnedBy'] == widget.uid ? 'by you' : 'by your partner'}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Unpin message',
                            onPressed: () => unawaited(_togglePin(pin.id)),
                            icon: const Icon(Icons.close),
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            unawaited(_openPinnedMessage(pin.id));
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openPinnedMessage(String id) async {
    try {
      final message = await _col(widget.coupleId, 'messages').doc(id).get();
      if (!mounted) return;
      if (!message.exists) {
        _toast(context, 'This pinned message is no longer available.');
        return;
      }
      await _jumpTo(id);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to open pinned message: $error');
    }
  }

  Future<void> _searchMessages() async {
    try {
      final result = await _history
          .limit(OurlyChat.searchScanLimit)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: cardSurface,
        builder: (sheetContext) => _ChatSearchSheet(
          messages: result.docs,
          onOpen: (id) {
            Navigator.pop(sheetContext);
            unawaited(_jumpTo(id));
          },
        ),
      );
    } catch (error) {
      if (mounted) _toast(context, 'Unable to search messages: $error');
    }
  }

  Future<void> _openMediaGallery() async {
    try {
      final result = await _col(widget.coupleId, 'messages')
          .orderBy('createdAt', descending: true)
          .limit(OurlyChat.mediaScanLimit)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      final media = result.docs
          .where((doc) => OurlyChat.mediaCategory(doc.data()) != null)
          .toList();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: cardSurface,
        builder: (sheetContext) => _ChatMediaGallery(
          messages: media,
          uid: widget.uid,
          onOpen: (id, url, type) {
            Navigator.pop(sheetContext);
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  backgroundColor: cream,
                  appBar: AppBar(title: const Text('Shared media')),
                  body: Center(
                    child: OurlyMediaMessage(url: url, type: type),
                  ),
                ),
              ),
            );
          },
        ),
      );
    } catch (error) {
      if (mounted) _toast(context, 'Unable to load shared media: $error');
    }
  }

  Future<void> _call() async {
    try {
      await OurlyAccount.openCall(widget.uid, widget.coupleId);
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
              leading: Icon(Icons.search_rounded, color: pink),
              title: const Text('Search messages'),
              onTap: () => Navigator.pop(ctx, 'search'),
            ),
            ListTile(
              leading: Icon(Icons.push_pin_outlined, color: pink),
              title: const Text('Pinned messages'),
              onTap: () => Navigator.pop(ctx, 'pins'),
            ),
            ListTile(
              leading: Icon(Icons.bookmark_border, color: pink),
              title: const Text('Saved messages'),
              onTap: () => Navigator.pop(ctx, 'saved'),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: pink),
              title: const Text('Shared media'),
              onTap: () => Navigator.pop(ctx, 'media'),
            ),
            ListTile(
              leading: Icon(Icons.palette_outlined, color: pink),
              title: const Text('Customize chat'),
              onTap: () => Navigator.pop(ctx, 'customize'),
            ),
            const Divider(height: 1),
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
      if (choice == 'search') {
        await _searchMessages();
      } else if (choice == 'pins') {
        await _openPins();
      } else if (choice == 'saved') {
        await _openSavedMessages();
      } else if (choice == 'media') {
        await _openMediaGallery();
      } else if (choice == 'customize') {
        await _customizeChat();
      } else if (choice == 'map') {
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

  Future<void> _customizeChat() async {
    final preferences = OurlyPreferences.instance;
    var dim = preferences.chatWallpaperDim;
    var blur = preferences.chatWallpaperBlur;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardSurface,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text(
                  'Chat appearance',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                const Text('Ourly app theme'),
                Text(
                  'Only changes appearance on this account and device.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: OurlyPreferences.chatThemes.entries.map((entry) {
                    final selected = preferences.chatTheme == entry.key;
                    return ChoiceChip(
                      label: Text(
                        entry.key[0].toUpperCase() + entry.key.substring(1),
                      ),
                      selected: selected,
                      avatar: CircleAvatar(backgroundColor: entry.value),
                      onSelected: (_) => unawaited(
                        preferences.setChatTheme(
                          widget.uid,
                          widget.coupleId,
                          entry.key,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Font preview · Ourly chat',
                        style: TextStyle(
                          fontFamily: switch (preferences.chatFontFamily) {
                            'serif' => 'serif',
                            'rounded' => 'sans-serif-rounded',
                            'monospace' => 'monospace',
                            _ => null,
                          },
                        ),
                      ),
                    ),
                    DropdownButton<String>(
                      value: preferences.chatFontFamily,
                      items: const [
                        DropdownMenuItem(
                          value: 'system',
                          child: Text('System'),
                        ),
                        DropdownMenuItem(value: 'serif', child: Text('Serif')),
                        DropdownMenuItem(
                          value: 'rounded',
                          child: Text('Rounded'),
                        ),
                        DropdownMenuItem(
                          value: 'monospace',
                          child: Text('Mono'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          unawaited(
                            preferences.setChatFont(
                              widget.uid,
                              widget.coupleId,
                              value,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => unawaited(
                      preferences.setChatFont(
                        widget.uid,
                        widget.coupleId,
                        'system',
                      ),
                    ),
                    child: const Text('Reset font'),
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.wallpaper_outlined),
                  title: const Text('Choose a wallpaper'),
                  subtitle: const Text('Saved only on this device'),
                  onTap: () async {
                    try {
                      if (kIsWeb) {
                        throw Exception(
                          'Local wallpapers are currently supported on mobile.',
                        );
                      }
                      final picked = await ImagePicker().pickImage(
                        source: ImageSource.gallery,
                        imageQuality: 85,
                        maxWidth: 1800,
                      );
                      if (!mounted || picked == null) return;
                      final root = await getApplicationSupportDirectory();
                      final directory = Directory(
                        '${root.path}${Platform.pathSeparator}chat_wallpapers',
                      );
                      await directory.create(recursive: true);
                      final destination =
                          '${directory.path}${Platform.pathSeparator}${widget.uid}_${widget.coupleId}.jpg';
                      await File(picked.path).copy(destination);
                      await preferences.setChatWallpaper(
                        widget.uid,
                        widget.coupleId,
                        destination,
                      );
                    } catch (error) {
                      if (context.mounted)
                        _toast(context, 'Unable to set wallpaper: $error');
                    }
                  },
                ),
                if (preferences.chatWallpaperPath != null) ...[
                  Text('Dim wallpaper · ${dim.toStringAsFixed(1)}'),
                  Slider(
                    value: dim,
                    max: 0.7,
                    onChanged: (value) => setSheetState(() => dim = value),
                    onChangeEnd: (value) => unawaited(
                      preferences.setChatWallpaperEffects(
                        widget.uid,
                        widget.coupleId,
                        dim: value,
                        blur: blur,
                      ),
                    ),
                  ),
                  Text('Wallpaper blur · ${blur.toStringAsFixed(0)}'),
                  Slider(
                    value: blur,
                    max: 12,
                    divisions: 12,
                    onChanged: (value) => setSheetState(() => blur = value),
                    onChangeEnd: (value) => unawaited(
                      preferences.setChatWallpaperEffects(
                        widget.uid,
                        widget.coupleId,
                        dim: dim,
                        blur: value,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final path = preferences.chatWallpaperPath;
                      await preferences.setChatWallpaper(
                        widget.uid,
                        widget.coupleId,
                        null,
                      );
                      if (path != null) {
                        try {
                          await File(path).delete();
                        } on FileSystemException catch (error) {
                          debugPrint('Ourly wallpaper cleanup failed: $error');
                        }
                      }
                      await preferences.setChatWallpaperEffects(
                        widget.uid,
                        widget.coupleId,
                        dim: 0,
                        blur: 0,
                      );
                      if (context.mounted) setSheetState(() {});
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove wallpaper'),
                  ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () async {
                      final path = preferences.chatWallpaperPath;
                      await preferences.resetChatAppearance(
                        widget.uid,
                        widget.coupleId,
                      );
                      if (path != null) {
                        try {
                          await File(path).delete();
                        } on FileSystemException catch (error) {
                          debugPrint('Ourly wallpaper cleanup failed: $error');
                        }
                      }
                      if (context.mounted) Navigator.pop(sheetContext);
                    },
                    child: const Text('Reset to default'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
    if (_choosingMedia) return;
    setState(() => _choosingMedia = true);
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
    } finally {
      if (mounted) setState(() => _choosingMedia = false);
    }
  }

  Future<void> _takePhoto() async {
    if (_choosingMedia) return;
    setState(() => _choosingMedia = true);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 75,
        maxWidth: 1400,
      );
      if (!mounted || file == null) return;
      await _sendAttachment(file, 'image');
    } catch (error) {
      if (mounted) _toast(context, 'Unable to take photo: $error');
    } finally {
      if (mounted) setState(() => _choosingMedia = false);
    }
  }

  Future<void> _sendAttachment(
    XFile file,
    String type, {
    _PendingMediaMessage? retry,
    String? mediaKind,
  }) async {
    final pending =
        retry ??
        _PendingMediaMessage(
          id: _col(widget.coupleId, 'messages').doc().id,
          file: file,
          type: type,
          caption: controller.text.trim(),
          reply: _reply == null ? null : Map<String, dynamic>.from(_reply!),
          mediaKind: mediaKind,
        );
    if (retry == null) {
      setState(() {
        _pendingMedia.insert(0, pending);
        _reply = null;
      });
      if (controller.text.trim() == pending.caption) controller.clear();
      _composerFocus.requestFocus();
    } else {
      setState(() => pending.status = _PendingMediaStatus.uploading);
    }
    widget.onDeliveryFailure(null);
    try {
      final asset = await OurlyMedia.upload(
        pending.file,
        type: pending.type,
        purpose: 'chat',
        coupleId: widget.coupleId,
      );
      final message = _col(widget.coupleId, 'messages').doc(pending.id);
      try {
        await message.set({
          'text': pending.caption,
          'senderId': widget.uid,
          'createdAt': FieldValue.serverTimestamp(),
          'type': pending.type,
          if (pending.mediaKind != null) 'mediaKind': pending.mediaKind,
          'mediaUrl': asset.secureUrl,
          if (asset.publicId != null) 'mediaPublicId': asset.publicId,
          'reply': ?pending.reply,
        });
        _recordStreakInteraction(
          coupleId: widget.coupleId,
          uid: widget.uid,
          kind: 'messages',
          sourceId: message.id,
        );
      } catch (_) {
        widget.onDeliveryFailure(
          pending.caption.isNotEmpty
              ? pending.caption
              : OurlyChat.preview({'type': pending.type}),
        );
        rethrow;
      }
      unawaited(
        OurlyNotifications.instance.requestDelivery(
          coupleId: widget.coupleId,
          kind: 'messages',
          documentId: message.id,
        ),
      );
      if (mounted) {
        setState(
          () => _pendingMedia.removeWhere((item) => item.id == pending.id),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => pending.status = _PendingMediaStatus.failed);
        _toast(context, 'Upload failed. Tap Retry on the message.');
      }
    }
  }

  Future<void> _voiceNote() async {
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
    final preferences = OurlyPreferences.instance;
    var category = 'Emoji';
    const emojiOptions = [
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
    ];
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final items = switch (category) {
            'Recent' => preferences.recentEmojis,
            'Favorites' => preferences.favoriteEmojis.toList(),
            _ => emojiOptions,
          };
          return SafeArea(
            child: SizedBox(
              height: 380,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 4,
                      children: ['Recent', 'Favorites', 'Emoji']
                          .map(
                            (value) => ChoiceChip(
                              label: Text(value),
                              selected: category == value,
                              onSelected: (_) =>
                                  setSheetState(() => category = value),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  Expanded(
                    child: items.isEmpty
                        ? Center(
                            child: Text('No ${category.toLowerCase()} yet'),
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: items.length,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 5,
                                  childAspectRatio: 0.9,
                                ),
                            itemBuilder: (_, index) {
                              final emoji = items[index];
                              final favorite = preferences.favoriteEmojis
                                  .contains(emoji);
                              return Stack(
                                children: [
                                  Positioned.fill(
                                    child: InkWell(
                                      onTap: () =>
                                          Navigator.pop(sheetContext, emoji),
                                      child: Center(
                                        child: Text(
                                          emoji,
                                          style: const TextStyle(fontSize: 30),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: IconButton(
                                      tooltip: favorite
                                          ? 'Remove favorite'
                                          : 'Add favorite',
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 28,
                                            height: 28,
                                          ),
                                      onPressed: () {
                                        unawaited(
                                          preferences.toggleFavoriteEmoji(
                                            widget.uid,
                                            emoji,
                                          ),
                                        );
                                        setSheetState(() {});
                                      },
                                      icon: Icon(
                                        favorite
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                        color: favorite ? pink : muted,
                                        size: 15,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || selected == null) return;
    unawaited(preferences.addRecentEmoji(widget.uid, selected));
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
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_stopTyping());
    controller.removeListener(_onComposerChanged);
    _composerFocus.removeListener(_onComposerFocusChanged);
    OurlyNotifications.instance.setActiveChat(null);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_pinsSubscription?.cancel());
    unawaited(_savedMessagesSubscription?.cancel());
    unawaited(_hiddenMessagesSubscription?.cancel());
    unawaited(_partnerReadSubscription?.cancel());
    unawaited(_partnerTypingSubscription?.cancel());
    _partnerTypingExpiryTimer?.cancel();
    unawaited(_connectivitySubscription?.cancel());
    _scroll.dispose();
    _composerFocus.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _loadOutbox() async {
    try {
      final pending = await OurlyChatOutbox.instance.load(
        widget.uid,
        widget.coupleId,
      );
      if (!mounted) return;
      setState(() {
        _outboxMessages = pending;
        _outboxLoaded = true;
      });
      unawaited(_flushOutbox());
    } catch (error) {
      debugPrint('Ourly encrypted chat queue could not be loaded: $error');
      if (mounted) {
        _toast(context, 'Unable to load saved messages: $error');
      }
    }
  }

  Future<bool> _hasNetworkConnection() async {
    try {
      final results = await _connectivity.checkConnectivity();
      _networkAvailable = results.any(
        (result) => result != ConnectivityResult.none,
      );
      return _networkAvailable;
    } catch (error) {
      debugPrint('Ourly network availability check failed: $error');
      _networkAvailable = false;
      return false;
    }
  }

  bool _isTransientNetworkError(Object error) =>
      error is FirebaseException &&
      const {
        'aborted',
        'cancelled',
        'deadline-exceeded',
        'network-request-failed',
        'unavailable',
      }.contains(error.code);

  Future<void> _flushOutbox() async {
    if (!mounted ||
        !_outboxLoaded ||
        _flushingOutbox ||
        FirebaseAuth.instance.currentUser?.uid != widget.uid) {
      return;
    }
    _flushingOutbox = true;
    try {
      if (!await _hasNetworkConnection()) return;
      final queuedMessages = _outboxMessages
          .where((message) => message.status == 'queued')
          .toList();
      if (queuedMessages.isEmpty) return;
      _sendingQueuedIds
        ..clear()
        ..addAll(queuedMessages.map((message) => message.id));
      if (mounted) setState(() {});

      final persistedIds = await FirebaseFirestore.instance
          .runTransaction<List<String>>((transaction) async {
            final coupleRef = FirebaseFirestore.instance
                .collection('couples')
                .doc(widget.coupleId);
            final couple = await transaction.get(coupleRef);
            final members =
                (couple.data()?['memberIds'] as List?)?.whereType<String>() ??
                const <String>[];
            final recipientUid = OurlyChat.partnerUid(members, widget.uid);
            if (recipientUid == null) {
              throw StateError(
                'The conversation no longer has a valid partner.',
              );
            }
            final deliverable = queuedMessages
                .where((message) => message.recipientUid == recipientUid)
                .toList();
            for (final message in deliverable) {
              transaction.set(
                _col(widget.coupleId, 'messages').doc(message.id),
                {
                  'text': message.text,
                  'senderId': widget.uid,
                  'createdAt': FieldValue.serverTimestamp(),
                  'reply': ?message.reply,
                },
              );
            }
            return deliverable.map((message) => message.id).toList();
          });

      final mismatchMessages = queuedMessages
          .where((message) => !persistedIds.contains(message.id))
          .toList();
      for (final message in mismatchMessages) {
        await _markQueuedFailed(message);
        if (mounted) {
          _toast(
            context,
            'A queued message was not sent because the conversation partner changed.',
          );
        }
      }

      for (final message in queuedMessages.where(
        (message) => persistedIds.contains(message.id),
      )) {
        _recordStreakInteraction(
          coupleId: widget.coupleId,
          uid: widget.uid,
          kind: 'messages',
          sourceId: message.id,
        );
        try {
          await OurlyChatOutbox.instance.remove(
            widget.uid,
            widget.coupleId,
            message.id,
          );
        } catch (error) {
          debugPrint('Ourly sent message remains in the secure queue: $error');
          if (mounted) {
            _toast(
              context,
              'Message sent, but local queue cleanup failed: $error',
            );
          }
          break;
        }
        if (mounted) {
          setState(() {
            _outboxMessages.removeWhere((entry) => entry.id == message.id);
          });
          widget.onDeliveryFailure(null);
        }
        unawaited(
          OurlyNotifications.instance.requestDelivery(
            coupleId: widget.coupleId,
            kind: 'messages',
            documentId: message.id,
          ),
        );
      }
    } catch (error) {
      if (_isTransientNetworkError(error) || !await _hasNetworkConnection()) {
        debugPrint('Ourly queued messages remain offline: $error');
        return;
      }
      debugPrint('Ourly queued message transaction failed: $error');
      for (final message in _outboxMessages.where(
        (entry) => entry.status == 'queued',
      )) {
        await _markQueuedFailed(message);
      }
      if (mounted) {
        widget.onDeliveryFailure(
          _outboxMessages.isEmpty ? null : _outboxMessages.last.text,
        );
        _toast(context, 'Message could not be sent. Tap Retry to try again.');
      }
    } finally {
      _sendingQueuedIds.clear();
      _flushingOutbox = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _markQueuedFailed(QueuedChatMessage message) async {
    try {
      await OurlyChatOutbox.instance.setFailed(
        widget.uid,
        widget.coupleId,
        message.id,
      );
      if (mounted) {
        setState(() {
          _outboxMessages = _outboxMessages
              .map(
                (entry) => entry.id == message.id
                    ? entry.copyWith(status: 'failed')
                    : entry,
              )
              .toList();
        });
      }
    } catch (error) {
      debugPrint('Ourly failed-message state could not be saved: $error');
      if (mounted) {
        _toast(context, 'Message remains saved for retry: $error');
      }
    }
  }

  Future<String> _recipientUidForQueue() async {
    final recipient = _partnerUid;
    if (recipient != null) return recipient;
    if (_outboxMessages.isNotEmpty) {
      return _outboxMessages.first.recipientUid;
    }
    final couple = await FirebaseFirestore.instance
        .collection('couples')
        .doc(widget.coupleId)
        .get();
    final members =
        (couple.data()?['memberIds'] as List?)?.whereType<String>() ??
        const <String>[];
    final resolved = OurlyChat.partnerUid(members, widget.uid);
    if (resolved == null) {
      throw StateError('Unable to verify your conversation partner.');
    }
    _partnerUid = resolved;
    return resolved;
  }

  Future<void> _retryQueuedMessage(QueuedChatMessage message) async {
    try {
      await OurlyChatOutbox.instance.retry(
        widget.uid,
        widget.coupleId,
        message.id,
      );
      if (!mounted) return;
      setState(() {
        _outboxMessages = _outboxMessages
            .map(
              (entry) => entry.id == message.id
                  ? entry.copyWith(status: 'queued')
                  : entry,
            )
            .toList();
      });
      widget.onDeliveryFailure(null);
      await _flushOutbox();
    } catch (error) {
      if (mounted) _toast(context, 'Unable to retry message: $error');
    }
  }

  Future<void> _discardQueuedMessage(QueuedChatMessage message) async {
    try {
      await OurlyChatOutbox.instance.remove(
        widget.uid,
        widget.coupleId,
        message.id,
      );
      if (!mounted) return;
      setState(() {
        _outboxMessages.removeWhere((entry) => entry.id == message.id);
      });
      if (_outboxMessages.every((entry) => entry.status != 'failed')) {
        widget.onDeliveryFailure(null);
      }
    } catch (error) {
      if (mounted) _toast(context, 'Unable to discard message: $error');
    }
  }

  /// Sends the typed message to Firestore (restores the text if it fails).
  Future<void> send() async {
    final value = controller.text.trim();
    if (value.isEmpty || _savingText) return;
    unawaited(_stopTyping());
    if (FirebaseAuth.instance.currentUser?.uid != widget.uid) {
      _toast(context, 'Sign in again before sending a message.');
      return;
    }
    final reply = _reply;
    setState(() => _savingText = true);
    try {
      if (!_outboxLoaded) await _loadOutbox();
      if (!_outboxLoaded) {
        throw StateError('Saved messages are not available. Please retry.');
      }
      final recipientUid = await _recipientUidForQueue();
      final queued = QueuedChatMessage(
        id: _col(widget.coupleId, 'messages').doc().id,
        recipientUid: recipientUid,
        text: value,
        createdAt: DateTime.now(),
        status: 'queued',
        reply: reply == null ? null : Map<String, dynamic>.from(reply),
      );
      await OurlyChatOutbox.instance.enqueue(
        widget.uid,
        widget.coupleId,
        queued,
      );
      if (!mounted) return;
      if (controller.text.trim() == value) controller.clear();
      setState(() {
        _reply = null;
        _outboxMessages = [..._outboxMessages, queued];
      });
      widget.onDeliveryFailure(null);
      unawaited(_flushOutbox());
    } catch (error) {
      if (mounted) {
        widget.onDeliveryFailure(value);
        if (controller.text.trim().isEmpty) controller.text = value;
        _toast(context, 'Unable to save message for sending: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _savingText = false);
        _composerFocus.requestFocus();
      }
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
              constraints: BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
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
              tooltip: 'Search messages',
              onPressed: _searchMessages,
              icon: Icon(Icons.search_rounded, color: ink),
              constraints: BoxConstraints.tightFor(width: 38, height: 40),
              padding: EdgeInsets.zero,
            ),
            IconButton(
              tooltip: 'Pinned messages',
              onPressed: _openPins,
              icon: Icon(Icons.push_pin_outlined, color: pink),
              constraints: BoxConstraints.tightFor(width: 38, height: 40),
              padding: EdgeInsets.zero,
            ),
            IconButton(
              onPressed: () => _call(),
              icon: Icon(Icons.call_rounded, color: pink),
              constraints: BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
            ),
            IconButton(
              onPressed: _chatOptions,
              icon: Icon(Icons.more_vert_rounded, color: ink),
              constraints: BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    ),
  );

  /// Confirms a reply source is still visible before showing its snapshot.
  Widget _replyPreview(
    Map<String, dynamic> reply, {
    bool quote = false,
    TextStyle? style,
  }) {
    final messageId = reply['messageId'];
    final senderName = reply['senderName'] as String? ?? 'Partner';
    Widget showPreview(String value, {bool jumpEnabled = false}) {
      if (quote) {
        return _replyQuoteCard(
          senderName,
          value,
          jumpEnabled && messageId is String ? messageId : null,
        );
      }
      return Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }

    if (messageId is! String ||
        messageId.isEmpty ||
        _hiddenMessageIds.contains(messageId)) {
      return showPreview('Message unavailable');
    }
    final stream = _replyMessageStreams.putIfAbsent(
      messageId,
      () => _col(widget.coupleId, 'messages').doc(messageId).snapshots(),
    );
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('Ourly reply source updates failed: ${snapshot.error}');
          return showPreview('Message unavailable');
        }
        if (!snapshot.hasData) {
          return showPreview('Loading reply...');
        }
        final source = snapshot.data!;
        if (!source.exists ||
            source.data()?['deletedForEveryone'] == true ||
            _hiddenMessageIds.contains(messageId)) {
          return showPreview('Message unavailable');
        }
        final preview = reply['preview'] as String? ?? 'Message unavailable';
        return showPreview(preview, jumpEnabled: true);
      },
    );
  }

  Widget _replyQuoteCard(
    String senderName,
    String preview, [
    String? messageId,
  ]) => InkWell(
    onTap: messageId == null ? null : () => _jumpTo(messageId),
    child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: pink.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: pink, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            senderName,
            style: TextStyle(color: pink, fontWeight: FontWeight.bold),
          ),
          Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    ),
  );

  /// One message bubble with its time underneath.
  Widget _bubble(
    String id,
    Map<String, dynamic> data,
    bool mine, {
    String? receipt,
  }) {
    final time = _hm(data['createdAt'] as Timestamp?);
    final sticker = data['mediaKind'] == 'sticker';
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
            padding: sticker
                ? EdgeInsets.zero
                : EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: sticker
                ? null
                : BoxDecoration(
                    color: mine
                        ? OurlyPreferences.instance.chatSentBubbleColor
                        : OurlyPreferences.instance.chatReceivedBubbleColor,
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(20),
                      topRight: Radius.circular(20),
                      bottomLeft: Radius.circular(mine ? 20 : 5),
                      bottomRight: Radius.circular(mine ? 5 : 20),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: OurlyPreferences.instance.chatAccentColor
                            .withValues(alpha: .06),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (data['deletedForEveryone'] == true)
                  Text(
                    'This message was deleted',
                    style: TextStyle(
                      color: OurlyPreferences.instance.chatBubbleTextColor,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else ...[
                  if (data['reply'] is Map &&
                      data['reply']['messageId'] is String)
                    _replyPreview(
                      Map<String, dynamic>.from(data['reply'] as Map),
                      quote: true,
                    ),
                  if (data['mediaUrl'] is String)
                    OurlyMediaMessage(
                      url: data['mediaUrl'] as String,
                      type: data['type'] as String? ?? 'image',
                      isSticker: sticker,
                    ),
                  if ((data['text'] as String? ?? '').isNotEmpty)
                    OurlyLinkText(
                      text: data['text'] as String,
                      style: TextStyle(
                        color: OurlyPreferences.instance.chatBubbleTextColor,
                        fontSize: 15,
                        height: 1.3,
                        fontFamily:
                            switch (OurlyPreferences.instance.chatFontFamily) {
                              'serif' => 'serif',
                              'rounded' => 'sans-serif-rounded',
                              'monospace' => 'monospace',
                              _ => null,
                            },
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (data['reactions'] is Map &&
              OurlyChat.reactionCounts(data['reactions'] as Map).isNotEmpty)
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Wrap(
                  spacing: 4,
                  children: OurlyChat.reactionCounts(data['reactions'] as Map)
                      .entries
                      .map((entry) {
                        final mine =
                            (data['reactions'] as Map)[widget.uid] == entry.key;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: mine
                                ? pink.withValues(alpha: .18)
                                : sentSurface,
                            borderRadius: BorderRadius.circular(16),
                            border: mine
                                ? Border.all(color: pink, width: .8)
                                : null,
                          ),
                          child: Text('${entry.key} ${entry.value}'),
                        );
                      })
                      .toList(),
                ),
              ),
            ),
          if (time.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 3, left: 4, right: 4),
              child: Column(
                crossAxisAlignment: mine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  Text(time, style: TextStyle(fontSize: 10.5, color: muted)),
                  if (receipt != null)
                    Text(
                      receipt,
                      style: TextStyle(
                        fontSize: 10,
                        color: receipt == 'Seen' ? pink : muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _onKeyboardContent(KeyboardInsertedContent content) async {
    final mime = content.mimeType.toLowerCase();
    const supported = {
      'image/gif',
      'image/png',
      'image/webp',
      'image/jpeg',
      'image/jpg',
    };
    if (!supported.contains(mime)) {
      if (mounted)
        _toast(context, 'This keyboard content format is not supported.');
      return;
    }
    final identity = content.uri.isEmpty
        ? '$mime:${content.data?.length}'
        : content.uri;
    if (!_keyboardContentIds.add(identity)) return;
    unawaited(
      Future<void>.delayed(const Duration(seconds: 5), () {
        _keyboardContentIds.remove(identity);
      }),
    );
    try {
      final file = content.hasData
          ? XFile.fromData(
              content.data!,
              name: mime == 'image/gif'
                  ? 'keyboard.gif'
                  : mime == 'image/webp'
                  ? 'keyboard.webp'
                  : 'keyboard.png',
              mimeType: mime,
            )
          : XFile(content.uri, mimeType: mime);
      await _sendAttachment(
        file,
        'image',
        mediaKind: mime == 'image/gif' ? 'gif' : 'sticker',
      );
    } catch (error) {
      if (mounted) _toast(context, 'Unable to send keyboard content: $error');
    }
  }

  Widget _typingIndicator() => AnimatedSwitcher(
    duration: const Duration(milliseconds: 180),
    child: _partnerTyping
        ? Padding(
            key: const ValueKey('partner-typing'),
            padding: const EdgeInsets.only(left: 18, right: 18, bottom: 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Partner is typing',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                  const SizedBox(width: 6),
                  const _TypingDots(),
                ],
              ),
            ),
          )
        : const SizedBox(key: ValueKey('partner-not-typing'), height: 0),
  );

  Widget _composer() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: 'Take a photo',
            onPressed: _choosingMedia ? null : _takePhoto,
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.camera_alt_outlined, color: pink),
          ),
          Expanded(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: Container(
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Choose a photo or video',
                      onPressed: _choosingMedia ? null : _attachments,
                      icon: Icon(
                        Icons.add_photo_alternate_outlined,
                        color: muted,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: _composerFocus,
                        contentInsertionConfiguration:
                            ContentInsertionConfiguration(
                              onContentInserted: _onKeyboardContent,
                              allowedMimeTypes: const [
                                'image/gif',
                                'image/png',
                                'image/webp',
                                'image/jpeg',
                              ],
                            ),
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(5000),
                        ],
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => send(),
                        decoration: InputDecoration(
                          hintText: OurlyPreferences.instance.translate(
                            'Type a message...',
                          ),
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 13,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Choose emoji',
                      onPressed: _emoji,
                      icon: Icon(Icons.emoji_emotions_outlined, color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, value, _) {
              final typing = value.text.trim().isNotEmpty;
              return GestureDetector(
                onTap: typing ? (_savingText ? null : send) : _voiceNote,
                child: Container(
                  width: 46,
                  height: 46,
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
  );

  Widget _messageList() {
    if (!_hiddenMessagesReady) {
      return Center(
        child: _hiddenMessagesError == null
            ? const CircularProgressIndicator()
            : const Text(
                'Unable to verify hidden messages. Reopen chat to retry.',
                textAlign: TextAlign.center,
              ),
      );
    }
    final docs = {
      for (final page in _pages)
        for (final doc in page) doc.id: doc,
    }.values.where((doc) => !_hiddenMessageIds.contains(doc.id)).toList();
    final documentIds = docs.map((doc) => doc.id).toSet();
    final queuedMessages = _outboxMessages
        .where((message) => !documentIds.contains(message.id))
        .toList()
        .reversed
        .toList();
    if (docs.isEmpty && queuedMessages.isEmpty && _pendingMedia.isEmpty)
      return const Center(child: Text('Say hello to your favorite person ♡'));
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: docs.length + queuedMessages.length + _pendingMedia.length + 1,
      itemBuilder: (context, i) {
        if (i < _pendingMedia.length) {
          return _pendingMediaBubble(_pendingMedia[i]);
        }
        final queuedIndex = i - _pendingMedia.length;
        if (queuedIndex < queuedMessages.length) {
          return _queuedMessage(queuedMessages[queuedIndex]);
        }
        final documentIndex = queuedIndex - queuedMessages.length;
        if (documentIndex == docs.length)
          return _hasMore
              ? TextButton(
                  onPressed: _loadingOlder ? null : _loadOlder,
                  child: Text(
                    _loadingOlder ? 'Loading...' : 'Load older messages',
                  ),
                )
              : const SizedBox(height: 8);
        final doc = docs[documentIndex];
        final data = doc.data();
        final mine = data['senderId'] == widget.uid;
        return OurlySwipeReply(
          key: _messageKeys.putIfAbsent(doc.id, GlobalKey.new),
          replyOnRightSwipe: !mine,
          onReply: () => unawaited(_replyTo(doc.id, data)),
          onLongPress: () => _actions(doc.id, data),
          child: _bubble(
            doc.id,
            data,
            mine,
            receipt: OurlyChat.deliveryStatus(
              senderUid: data['senderId'] as String? ?? '',
              currentUid: widget.uid,
              recipientUid: _partnerUid ?? '',
              receiptUid: _partnerReadUid,
              pending: doc.metadata.hasPendingWrites,
              failed: false,
              messageId: doc.id,
              messageAt: data['createdAt'] as Timestamp?,
              readMessageId: _partnerReadMessageId,
              readAt: _partnerReadAt,
            ),
          ),
        );
      },
    );
  }

  Widget _pendingMediaBubble(_PendingMediaMessage pending) {
    final failed = pending.status == _PendingMediaStatus.failed;
    return Align(
      key: ValueKey('pending-media-${pending.id}'),
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .74,
        ),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: OurlyPreferences.instance.chatSentBubbleColor,
          borderRadius: BorderRadius.circular(18),
          border: failed
              ? Border.all(color: Theme.of(context).colorScheme.error)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  pending.type == 'video'
                      ? Icons.videocam_outlined
                      : pending.type == 'audio'
                      ? Icons.mic_none_rounded
                      : Icons.photo_outlined,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    failed ? 'Upload failed' : 'Uploading…',
                    style: TextStyle(
                      color: failed
                          ? Theme.of(context).colorScheme.error
                          : muted,
                    ),
                  ),
                ),
                if (failed)
                  IconButton(
                    tooltip: 'Retry upload',
                    onPressed: () => unawaited(
                      _sendAttachment(
                        pending.file,
                        pending.type,
                        retry: pending,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            ),
            if (pending.caption.isNotEmpty) Text(pending.caption),
          ],
        ),
      ),
    );
  }

  Widget _queuedMessage(QueuedChatMessage message) {
    final failed = message.status == 'failed';
    final sendingNow = _sendingQueuedIds.contains(message.id);
    final label = failed
        ? 'Failed'
        : sendingNow
        ? 'Sending'
        : _networkAvailable
        ? 'Queued'
        : 'Waiting for connection';
    return Align(
      key: ValueKey('queued-message-${message.id}'),
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .74,
        ),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        decoration: BoxDecoration(
          color: OurlyPreferences.instance.chatSentBubbleColor,
          borderRadius: BorderRadius.circular(18),
          border: failed
              ? Border.all(color: Theme.of(context).colorScheme.error)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (message.reply != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: OurlyPreferences.instance.chatAccentColor.withValues(
                    alpha: 0.1,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _replyPreview(
                  message.reply!,
                  style: TextStyle(color: ink, fontSize: 12),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(message.text, style: TextStyle(color: ink)),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: failed ? Theme.of(context).colorScheme.error : muted,
                  ),
                ),
                if (failed)
                  IconButton(
                    tooltip: 'Retry message',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => unawaited(_retryQueuedMessage(message)),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                if (failed)
                  IconButton(
                    tooltip: 'Discard message',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => unawaited(_discardQueuedMessage(message)),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _header(),
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (OurlyPreferences.instance.chatWallpaperPath case final path?)
              ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: OurlyPreferences.instance.chatWallpaperBlur,
                  sigmaY: OurlyPreferences.instance.chatWallpaperBlur,
                ),
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.expand(),
                ),
              ),
            if (OurlyPreferences.instance.chatWallpaperPath != null &&
                OurlyPreferences.instance.chatWallpaperDim > 0)
              ColoredBox(
                color: Colors.black.withValues(
                  alpha: OurlyPreferences.instance.chatWallpaperDim,
                ),
              ),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_historyError != null)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Unable to load messages. Check your connection.',
                    ),
                    TextButton(
                      onPressed: () async {
                        if (_pages.isEmpty) {
                          setState(() {
                            _loading = true;
                            _historyError = null;
                          });
                          await _loadInitial();
                        } else {
                          setState(() => _historyError = null);
                          await _loadOlder();
                        }
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else
              _messageList(),
            if (_showJumpToLatest)
              Positioned(
                right: 18,
                bottom: 14,
                child: FloatingActionButton.small(
                  heroTag: 'main-chat-latest',
                  tooltip: 'Jump to latest message',
                  onPressed: _jumpToLatest,
                  child: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ),
          ],
        ),
      ),
      if (!_networkAvailable)
        Container(
          width: double.infinity,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          child: const Text(
            'Offline · messages will send when connection returns',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12),
          ),
        ),
      if (_reply != null)
        Container(
          color: cardSurface,
          child: ListTile(
            leading: Icon(Icons.reply, color: pink),
            title: Text('Replying to ${_reply!['senderName']}', maxLines: 1),
            subtitle: _replyPreview(_reply!),
            trailing: IconButton(
              tooltip: 'Cancel reply',
              onPressed: () => setState(() => _reply = null),
              icon: const Icon(Icons.close),
            ),
          ),
        ),
      _typingIndicator(),
      _composer(),
    ],
  );
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 24,
    height: 18,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(3, (index) {
        final start = index * .18;
        final end = start + .42;
        return FadeTransition(
          opacity: CurvedAnimation(
            parent: _controller,
            curve: Interval(start, end, curve: Curves.easeInOut),
          ),
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
            ),
          ),
        );
      }),
    ),
  );
}

class _ChatSearchSheet extends StatefulWidget {
  const _ChatSearchSheet({required this.messages, required this.onOpen});
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> messages;
  final ValueChanged<String> onOpen;

  @override
  State<_ChatSearchSheet> createState() => _ChatSearchSheetState();
}

class _ChatSearchSheetState extends State<_ChatSearchSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = widget.messages
        .where(
          (message) => OurlyChat.matchesSearch(message.data(), _query.text),
        )
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .84,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
              child: TextField(
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: 'Search messages',
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _query.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Searches the latest ${OurlyChat.searchScanLimit} messages',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            ),
            Expanded(
              child: _query.text.trim().isEmpty
                  ? const Center(child: Text('Enter a phrase to search.'))
                  : matches.isEmpty
                  ? const Center(child: Text('No matching messages found.'))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final message = matches[index];
                        final data = message.data();
                        final time = data['createdAt'];
                        return ListTile(
                          leading: Icon(
                            data['senderId'] ==
                                    FirebaseAuth.instance.currentUser?.uid
                                ? Icons.call_made_rounded
                                : Icons.call_received_rounded,
                            color: pink,
                          ),
                          title: RichText(
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            text: _highlightMatch(
                              data['text'] as String? ?? '',
                              _query.text.trim(),
                            ),
                          ),
                          subtitle: Text(
                            time is Timestamp
                                ? _shortDate(time.toDate())
                                : 'Date unavailable',
                          ),
                          onTap: () => widget.onOpen(message.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

TextSpan _highlightMatch(String text, String query) {
  return TextSpan(
    style: TextStyle(color: ink),
    children: [
      for (final segment in OurlyChat.searchHighlightSegments(text, query))
        TextSpan(
          text: segment.$1,
          style: segment.$2
              ? TextStyle(
                  color: pink,
                  fontWeight: FontWeight.w800,
                  backgroundColor: pink.withValues(alpha: .14),
                )
              : null,
        ),
    ],
  );
}

class _ChatMediaGallery extends StatelessWidget {
  const _ChatMediaGallery({
    required this.messages,
    required this.uid,
    required this.onOpen,
  });
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> messages;
  final String uid;
  final void Function(String id, String url, String type) onOpen;

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _category(
    String category,
  ) => messages
      .where((message) => OurlyChat.mediaCategory(message.data()) == category)
      .toList();

  Widget _thumbnail(String? url, String type) {
    final fallback = type == 'video'
        ? Icons.play_circle_outline_rounded
        : type == 'audio'
        ? Icons.graphic_eq_rounded
        : Icons.broken_image_outlined;
    if (url == null) {
      return Icon(fallback, color: pink, size: 32);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url,
        width: 68,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Icon(fallback, color: pink, size: 32),
      ),
    );
  }

  Widget _list(String category) {
    final items = _category(category);
    if (items.isEmpty) {
      return Center(child: Text('No ${category.toLowerCase()} shared yet.'));
    }
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final message = items[index];
        final data = message.data();
        final type = data['type'] as String? ?? '';
        final mediaUrl = data['mediaUrl'];
        final timestamp = data['createdAt'];
        final sender = data['senderId'] == uid ? 'You' : 'Partner';
        final usableUrl =
            mediaUrl is String &&
                (Uri.tryParse(mediaUrl)?.hasScheme ?? false) &&
                (Uri.tryParse(mediaUrl)?.scheme == 'https')
            ? mediaUrl
            : null;
        return ListTile(
          leading: _thumbnail(
            usableUrl == null
                ? null
                : OurlyChat.mediaThumbnailUrl(usableUrl, type),
            type,
          ),
          title: Text(
            sender,
            style: TextStyle(color: ink, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            timestamp is Timestamp
                ? _shortDate(timestamp.toDate())
                : 'Date unavailable',
          ),
          trailing: Icon(Icons.open_in_new_rounded, color: muted, size: 18),
          onTap: usableUrl == null
              ? null
              : () => onOpen(message.id, usableUrl, type),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .84,
      child: DefaultTabController(
        length: 3,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Shared media',
                  style: TextStyle(
                    color: ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            TabBar(
              labelColor: pink,
              tabs: [
                Tab(text: 'Photos'),
                Tab(text: 'Videos'),
                Tab(text: 'Voice'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _list('Photos'),
                  _list('Videos'),
                  _list('Voice Messages'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                'Showing attachments from the latest ${OurlyChat.mediaScanLimit} messages.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Plans / Notes editor (bottom sheet shared by both)
// ---------------------------------------------------------------------------
/// Opens the add/edit sheet for a plan or a note. [kind] is 'plans' or 'notes'.
Future<bool?> _showItemEditor(
  BuildContext context, {
  required String kind,
  required String coupleId,
  required String uid,
  DocumentSnapshot<Map<String, dynamic>>? doc,
}) async {
  return showModalBottomSheet<bool>(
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

Future<bool> _confirmAndDeleteItem(
  BuildContext context, {
  required String kind,
  required DocumentSnapshot<Map<String, dynamic>> doc,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete this item?'),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  try {
    await doc.reference.delete();
    for (final lead in ourlyReminderLeadLabels.keys) {
      await OurlyNotifications.instance.cancelSmartReminder(
        OurlySmartReminders.eventKey(kind, doc.id, lead),
      );
    }
    return true;
  } catch (error) {
    if (context.mounted) _toast(context, 'Unable to delete: $error');
    return false;
  }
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
      await ref.set({
        'title': title.text.trim(),
        'body': body.text.trim(),
        'authorId': widget.doc?.data()?['authorId'] ?? widget.uid,
        'category': category,
        'updatedAt': FieldValue.serverTimestamp(),
        if (widget.doc == null) 'createdAt': FieldValue.serverTimestamp(),
        if (date != null) 'date': Timestamp.fromDate(date!),
        if (isPlan) 'remindAt': FieldValue.delete(),
        if (isPlan && time.isNotEmpty) 'time': time,
      }, SetOptions(merge: true));
      if (widget.doc == null) {
        _recordStreakInteraction(
          coupleId: widget.coupleId,
          uid: widget.uid,
          kind: widget.kind,
          sourceId: ref.id,
        );
      }
      await _syncLocalReminders(ref.id);
      if (widget.doc == null) {
        unawaited(
          OurlyNotifications.instance.requestDelivery(
            coupleId: widget.coupleId,
            kind: widget.kind,
            documentId: ref.id,
          ),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) _toast(context, 'Unable to save: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove() async {
    if (busy || widget.doc == null) return;
    setState(() => busy = true);
    final deleted = await _confirmAndDeleteItem(
      context,
      kind: widget.kind,
      doc: widget.doc!,
    );
    if (deleted && mounted) Navigator.pop(context, true);
    if (mounted) setState(() => busy = false);
  }

  Future<void> _cancelLocalReminders(String id) async {
    for (final lead in ourlyReminderLeadLabels.keys) {
      await OurlyNotifications.instance.cancelSmartReminder(
        OurlySmartReminders.eventKey(widget.kind, id, lead),
      );
    }
  }

  Future<void> _syncLocalReminders(String id) async {
    await _cancelLocalReminders(id);
    if (date == null) return;
    final preference = isPlan
        ? (category == 'Class' ? 'Class Reminders' : 'Plan Reminders')
        : 'Note Alerts';
    if (!OurlyPreferences.instance.enabled(preference)) return;
    final event = OurlySmartReminders.eventTime(date!, isPlan ? time : '');
    for (final lead in OurlyPreferences.instance.reminderLeadMinutes) {
      final scheduled = event.subtract(Duration(minutes: lead));
      if (!scheduled.isAfter(DateTime.now())) continue;
      await OurlyNotifications.instance.scheduleSmartReminder(
        eventKey: OurlySmartReminders.eventKey(widget.kind, id, lead),
        scheduledAt: scheduled,
        title: isPlan ? 'Upcoming plan' : 'Note reminder',
        body: 'Open Ourly to view your shared ${isPlan ? 'plan' : 'note'}.',
        type: widget.kind,
        coupleId: widget.coupleId,
      );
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
            ...[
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
                  if (isPlan) ...[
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
                ],
              ),
            ],
            if (date != null)
              Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Reminder timing follows your Notification settings. Date-only reminders use 9:00 AM on this device.',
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

class _ItemDetailPage extends StatelessWidget {
  const _ItemDetailPage({
    required this.kind,
    required this.coupleId,
    required this.uid,
    required this.reference,
  });

  final String kind, coupleId, uid;
  final DocumentReference<Map<String, dynamic>> reference;

  bool get isPlan => kind == 'plans';

  Future<void> _edit(
    BuildContext context,
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    await _showItemEditor(
      context,
      kind: kind,
      coupleId: coupleId,
      uid: uid,
      doc: doc,
    );
  }

  Future<void> _delete(
    BuildContext context,
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final deleted = await _confirmAndDeleteItem(context, kind: kind, doc: doc);
    if (deleted && context.mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: reference.snapshots(),
        builder: (context, snapshot) {
          final data = snapshot.data?.data();
          if (snapshot.hasError) {
            return Scaffold(
              appBar: AppBar(),
              body: _ErrorView(message: '${snapshot.error}'),
            );
          }
          if (!snapshot.hasData) return const Scaffold(body: _Loading());
          if (data == null) {
            return Scaffold(
              appBar: AppBar(title: const Text('Item unavailable')),
              body: const Center(child: Text('This item was deleted.')),
            );
          }
          final title = data['title'] as String? ?? '';
          final body = data['body'] as String? ?? '';
          final category =
              data['category'] as String? ?? (isPlan ? 'Plan' : 'Notes');
          final date = (data['date'] as Timestamp?)?.toDate();
          final time = data['time'] as String? ?? '';
          final completed = data['completed'] == true;
          return Scaffold(
            appBar: AppBar(
              title: Text(category),
              actions: [
                IconButton(
                  tooltip: 'Edit',
                  onPressed: () => _edit(context, snapshot.data!),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () => _delete(context, snapshot.data!),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                child: Opacity(
                  opacity: completed ? .62 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: completed ? muted : ink,
                          fontSize: 30,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          decoration: completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      if (completed)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Row(
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                color: muted,
                                size: 19,
                              ),
                              const SizedBox(width: 6),
                              Text('Completed', style: TextStyle(color: muted)),
                            ],
                          ),
                        ),
                      if (date != null || time.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            [
                              if (date != null) _shortDate(date),
                              if (time.isNotEmpty) time,
                            ].join(' • '),
                            style: TextStyle(color: muted, fontSize: 14),
                          ),
                        ),
                      const SizedBox(height: 24),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: cardSurface,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: SelectableText(
                          body.isEmpty ? 'No description.' : body,
                          style: TextStyle(
                            color: body.isEmpty ? muted : ink,
                            fontSize: 16,
                            height: 1.55,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}

// ---------------------------------------------------------------------------
// Plans (calendar + list)
// ---------------------------------------------------------------------------
class _PlansPage extends StatefulWidget {
  const _PlansPage({
    required this.coupleId,
    required this.uid,
    required this.active,
  });
  final String coupleId, uid;
  final bool active;
  @override
  State<_PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<_PlansPage> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? selected;
  String filter = 'All';
  bool _ackQueued = false;

  void _acknowledgeWhenLoaded() {
    if (_ackQueued) return;
    _ackQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ackQueued = false;
      if (mounted && widget.active) {
        unawaited(OurlyUnreadBadges.instance.markRead('plans'));
      }
    });
  }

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
              if (widget.active) _acknowledgeWhenLoaded();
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
                            completed: data['completed'] == true,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _ItemDetailPage(
                                  kind: 'plans',
                                  coupleId: widget.coupleId,
                                  uid: widget.uid,
                                  reference: d.reference,
                                ),
                              ),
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
  const _NotesPage({
    required this.coupleId,
    required this.uid,
    required this.active,
  });
  final String coupleId, uid;
  final bool active;
  @override
  State<_NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<_NotesPage> {
  String filter = 'All';
  bool _ackQueued = false;

  void _acknowledgeWhenLoaded() {
    if (_ackQueued) return;
    _ackQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ackQueued = false;
      if (mounted && widget.active) {
        unawaited(OurlyUnreadBadges.instance.markRead('notes'));
      }
    });
  }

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
              if (widget.active) _acknowledgeWhenLoaded();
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
                    completed: data['completed'] == true,
                    trailing: preview.isEmpty || created == null
                        ? null
                        : _shortDate(created),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _ItemDetailPage(
                          kind: 'notes',
                          coupleId: widget.coupleId,
                          uid: widget.uid,
                          reference: d.reference,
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

// ---------------------------------------------------------------------------
// Memories (photo grid) + viewer + editor
// ---------------------------------------------------------------------------
class _MemoriesPage extends StatefulWidget {
  const _MemoriesPage({
    required this.coupleId,
    required this.uid,
    required this.active,
  });
  final String coupleId, uid;
  final bool active;
  @override
  State<_MemoriesPage> createState() => _MemoriesPageState();
}

class _MemoriesPageState extends State<_MemoriesPage> {
  String filter = 'Photos';
  bool _ackQueued = false;

  void _acknowledgeWhenLoaded() {
    if (_ackQueued) return;
    _ackQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ackQueued = false;
      if (mounted && widget.active) {
        unawaited(OurlyUnreadBadges.instance.markRead('memories'));
      }
    });
  }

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
          builder: (_) => OurlyMemoryPhotoViewer(
            image: NetworkImage(data['photoUrl'] as String),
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
              if (widget.active) _acknowledgeWhenLoaded();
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
      OurlyMediaAsset? uploadedAsset;
      if (pickedFile != null) {
        uploadedAsset = await OurlyMedia.upload(
          pickedFile!,
          type: pickedVideo ? 'video' : 'image',
          purpose: 'memory',
          coupleId: widget.coupleId,
        );
      }
      await ref.set({
        'title': title.text.trim(),
        'body': body.text.trim(),
        'authorId': widget.doc?.data()?['authorId'] ?? widget.uid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (widget.doc == null) 'createdAt': FieldValue.serverTimestamp(),
        if (date != null) 'date': Timestamp.fromDate(date!),
        if (uploadedAsset != null && !pickedVideo)
          'photoUrl': uploadedAsset.secureUrl,
        if (uploadedAsset != null && !pickedVideo)
          'videoUrl': FieldValue.delete(),
        if (uploadedAsset != null && !pickedVideo)
          'photoPublicId': uploadedAsset.publicId ?? FieldValue.delete(),
        if (uploadedAsset != null && pickedVideo)
          'videoUrl': uploadedAsset.secureUrl,
        if (uploadedAsset != null && pickedVideo)
          'photoUrl': FieldValue.delete(),
        if (uploadedAsset != null && pickedVideo)
          'videoPublicId': uploadedAsset.publicId ?? FieldValue.delete(),
        if (uploadedAsset != null && pickedVideo)
          'photoPublicId': FieldValue.delete(),
        if (uploadedAsset != null && !pickedVideo)
          'videoPublicId': FieldValue.delete(),
      }, SetOptions(merge: true));
      if (widget.doc == null) {
        _recordStreakInteraction(
          coupleId: widget.coupleId,
          uid: widget.uid,
          kind: 'memories',
          sourceId: ref.id,
        );
        unawaited(
          OurlyNotifications.instance.requestDelivery(
            coupleId: widget.coupleId,
            kind: 'memories',
            documentId: ref.id,
          ),
        );
      }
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
    this.color,
    this.value,
    this.subtitle,
    this.trailing,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final Color? color;
  final String? value, subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final color = this.color ?? Theme.of(context).colorScheme.primary;
    return InkWell(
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
                    Text(
                      subtitle!,
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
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
              trailing: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('couples')
                    .doc(coupleId)
                    .snapshots(),
                builder: (_, snap) {
                  final data = snap.data?.data();
                  final expiresAt = data?['inviteExpiresAt'];
                  final code = data?['inviteCode'] as String?;
                  final paired =
                      (data?['memberIds'] as List? ?? []).length >= 2;
                  final expired =
                      expiresAt is! Timestamp ||
                      expiresAt.compareTo(Timestamp.now()) <= 0;
                  return SelectableText(
                    paired
                        ? 'Partner connected'
                        : code == null
                        ? 'Unavailable'
                        : expired
                        ? 'Expired · tap to renew'
                        : code,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: paired || expired ? muted : ink,
                    ),
                  );
                },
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
            await OurlyForegroundLocationSharing.stopForUser(uid);
            await OurlyHomeLocations.disableGeofence();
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
                icon: Icons.system_update_rounded,
                title: 'Check for Updates',
                color: pink,
                onTap: OurlyUpdateGate.requestCheck,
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
              _AppLockSetting(),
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

class _AppLockSetting extends StatefulWidget {
  const _AppLockSetting();

  @override
  State<_AppLockSetting> createState() => _AppLockSettingState();
}

class _AppLockSettingState extends State<_AppLockSetting> {
  bool _busy = false;

  Future<void> _change(bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    final saved = await OurlyAppLock.instance.setEnabled(value);
    if (!saved && mounted) {
      _toast(
        context,
        OurlyAppLock.instance.error ?? 'Unable to change App Lock.',
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _chooseDelay() async {
    final selected = await showModalBottomSheet<OurlyAppLockDelay>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: RadioGroup<OurlyAppLockDelay>(
          groupValue: OurlyAppLock.instance.delay,
          onChanged: (value) {
            if (value != null) Navigator.pop(sheetContext, value);
          },
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Lock after leaving Ourly'),
                subtitle: Text(
                  'Longer delays and manual-only locking reduce privacy. A fresh app launch is always locked.',
                ),
              ),
              for (final option in OurlyAppLockDelay.values)
                RadioListTile<OurlyAppLockDelay>(
                  value: option,
                  title: Text(option.label),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) await OurlyAppLock.instance.setDelay(selected);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OurlyAppLock.instance,
    builder: (context, _) => _MenuRow(
      icon: Icons.fingerprint_rounded,
      title: 'App Lock',
      subtitle: OurlyAppLock.instance.enabled
          ? 'Lock ${OurlyAppLock.instance.delay.label.toLowerCase()}'
          : 'Fingerprint, face, or device screen lock',
      color: ink,
      onTap: OurlyAppLock.instance.enabled ? _chooseDelay : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (OurlyAppLock.instance.enabled)
            const Icon(Icons.chevron_right_rounded),
          Switch(
            value: OurlyAppLock.instance.enabled,
            onChanged: _busy ? null : _change,
          ),
        ],
      ),
    ),
  );
}

class _NotificationsPage extends StatefulWidget {
  const _NotificationsPage();
  @override
  State<_NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<_NotificationsPage> {
  Object? _readError;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      OurlyNotifications.instance.markAllNotificationsRead(uid).catchError((
        Object error,
      ) {
        if (!mounted) return;
        setState(() => _readError = error);
      });
    }
  }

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
        if (_readError != null)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Unread notifications could not be cleared. Check your connection.',
            ),
          ),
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
        _SectionTitle('Dates and milestones'),
        _MenuCard(
          children: [
            _row(Icons.local_fire_department_rounded, pink, 'Streak Alerts'),
            _row(Icons.cake_outlined, peach, 'Special Date Reminders'),
            _row(Icons.auto_awesome_outlined, lilac, 'Milestone Reminders'),
          ],
        ),
        _SectionTitle('Reminder timing'),
        _MenuCard(
          children: ourlyReminderLeadLabels.entries
              .map(
                (entry) => _MenuRow(
                  icon: Icons.schedule_rounded,
                  title: entry.value,
                  color: pink,
                  trailing: Checkbox(
                    value: OurlyPreferences.instance.reminderLeadMinutes
                        .contains(entry.key),
                    onChanged: (_) async {
                      await OurlyPreferences.instance.toggleReminderLead(
                        entry.key,
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              )
              .toList(),
        ),
        _SectionTitle('Memories'),
        _MenuCard(
          children: [
            _row(Icons.photo_library_rounded, lilac, 'Shared Memories'),
            _row(Icons.home_work_rounded, sky, 'Home Departure Alerts'),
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
