import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device appearance and per-account notification choices survive app restarts.
class OurlyPreferences extends ChangeNotifier with WidgetsBindingObserver {
  OurlyPreferences._();
  static final instance = OurlyPreferences._();
  SharedPreferences? _storage;
  bool _observingBrightness = false;
  ThemeMode themeMode = ThemeMode.light;
  String language = 'en';
  bool remember = true;
  String? uid;
  final Map<String, bool> notifications = {};
  static const notificationNames = [
    'New Messages',
    'Message Previews',
    'Plan Reminders',
    'Class Reminders',
    'Note Alerts',
    'Shared Memories',
    'App Updates',
  ];

  bool get isDark =>
      themeMode == ThemeMode.dark ||
      (themeMode == ThemeMode.system &&
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              Brightness.dark);
  Color get surface => isDark ? const Color(0xFF2B222D) : Colors.white;
  bool enabled(String name) => notifications[name] ?? true;

  @override
  void didChangePlatformBrightness() {
    if (themeMode == ThemeMode.system) notifyListeners();
  }

  Future<void> initialize({bool observeBrightness = true}) async {
    if (observeBrightness && !_observingBrightness) {
      WidgetsBinding.instance.addObserver(this);
      _observingBrightness = true;
    }
    _storage = await SharedPreferences.getInstance();
    themeMode = ThemeMode.values.firstWhere(
      (mode) => mode.name == _storage!.getString('theme'),
      orElse: () => ThemeMode.light,
    );
    language = _storage!.getString('language') == 'fil' ? 'fil' : 'en';
    remember = _storage!.getBool('remember') ?? true;
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode value) async {
    themeMode = value;
    notifyListeners();
    await _storage?.setString('theme', value.name);
  }

  Future<void> setLanguage(String value) async {
    language = value == 'fil' ? 'fil' : 'en';
    notifyListeners();
    await _storage?.setString('language', language);
  }

  Future<void> setRemember(bool value) async {
    remember = value;
    notifyListeners();
    await _storage?.setBool('remember', value);
  }

  void loadUser(String? value) {
    uid = value;
    notifications.clear();
    final saved = value == null
        ? null
        : _storage?.getString('notifications.$value');
    if (saved != null) {
      try {
        final data = jsonDecode(saved) as Map<String, dynamic>;
        for (final name in notificationNames) {
          if (data[name] is bool) notifications[name] = data[name] as bool;
        }
      } catch (_) {
        notifications.clear();
      }
    }
    notifyListeners();
  }

  Future<void> setNotification(String name, bool value) async {
    if (!notificationNames.contains(name)) return;
    notifications[name] = value;
    notifyListeners();
    if (uid != null) {
      await _storage?.setString(
        'notifications.$uid',
        jsonEncode(notifications),
      );
    }
  }

  Future<void> applyRemoteNotifications(Map<String, dynamic> values) async {
    var changed = false;
    for (final name in notificationNames) {
      if (values[name] is bool && enabled(name) != values[name]) {
        notifications[name] = values[name] as bool;
        changed = true;
      }
    }
    if (!changed) return;
    notifyListeners();
    if (uid != null)
      await _storage?.setString(
        'notifications.$uid',
        jsonEncode(notifications),
      );
  }

  String translate(String text) =>
      language == 'fil' ? (_filipino[text] ?? text) : text;
}

/// Only UI labels use this widget; user-authored content stays unchanged.
class OurlyText extends StatelessWidget {
  const OurlyText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.semanticsLabel,
    this.softWrap,
  });
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final String? semanticsLabel;
  final bool? softWrap;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OurlyPreferences.instance,
    builder: (_, _) => Text(
      OurlyPreferences.instance.translate(data),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      semanticsLabel: semanticsLabel,
      softWrap: softWrap,
    ),
  );
}

const _filipino = {
  'Good morning': 'Magandang umaga',
  'Good afternoon': 'Magandang hapon',
  'Good evening': 'Magandang gabi',
  'Another day with you ♥': 'Isa pang araw na kasama ka ♥',
  'Email': 'Email',
  'Password': 'Password',
  'Your name': 'Pangalan mo',
  'Photo': 'Larawan',
  'Video': 'Video',
  'Voice note': 'Mensaheng boses',
  'Play video': 'I-play ang video',
  'Partner profile': 'Profile ng kapareha',
  'Copy invitation code': 'Kopyahin ang invitation code',
  'Please wait...': 'Sandali lang...',
  'Continue': 'Magpatuloy',
  'Verify email': 'Beripikahin ang email',
  'Change photo': 'Palitan ang larawan',
  'New photo selected': 'Napili ang bagong larawan',
  'Phone number': 'Numero ng telepono',
  'Video call link': 'Link para sa video call',
  'Choose date': 'Pumili ng petsa',
  'Add time': 'Magdagdag ng oras',
  'New plan ♡': 'Bagong plano ♡',
  'New note ♡': 'Bagong tala ♡',
  'Edit plan': 'I-edit ang plano',
  'Edit note': 'I-edit ang tala',
  'Your notes start here ♡': 'Dito nagsisimula ang mga tala natin ♡',
  'Your memories start here ♡': 'Dito nagsisimula ang mga alaala natin ♡',
  'Tap + to add your first one': 'I-tap ang + para magsimula',
  'Tap to add a photo or video': 'Magdagdag ng larawan o video',
  'Type a message...': 'Mag-type ng mensahe...',
  'Our private chat': 'Ang ating pribadong usapan',
  'Welcome back\nto our space ♥': 'Maligayang pagbabalik\nsa ating espasyo ♥',
  'Create your\naccount ♥': 'Gumawa ng\naccount mo ♥',
  "Don't have an account? ": 'Wala ka pang account? ',
  'Already have an account? ': 'May account ka na? ',
  'Keep what\nmatters, together': 'Ingatan ang\nmahalaga, nang magkasama',
  'Home': 'Tahanan',
  'Chat': 'Usapan',
  'Plans': 'Mga Plano',
  'Notes': 'Mga Tala',
  'Memories': 'Mga Alaala',
  'Messages': 'Mga Mensahe',
  'Profile': 'Profile',
  'Settings': 'Mga Setting',
  'Notifications': 'Mga Abiso',
  'Account': 'Account',
  'App': 'App',
  'Data': 'Datos',
  'Edit Profile': 'I-edit ang Profile',
  'Edit profile': 'I-edit ang profile',
  'Profile Information': 'Impormasyon ng Profile',
  'Change Password': 'Palitan ang Password',
  'Connected Account': 'Nakakonektang Account',
  'App Settings': 'Mga Setting ng App',
  'App Language': 'Wika ng App',
  'Theme': 'Tema',
  'Light': 'Maliwanag',
  'Dark': 'Madilim',
  'System': 'Ayon sa Device',
  'Export Data': 'I-export ang Datos',
  'Delete Account': 'Burahin ang Account',
  'Sign out': 'Mag-sign out',
  'Sign In': 'Mag-sign in',
  'Sign Up': 'Mag-sign up',
  'Create account': 'Gumawa ng account',
  'Get Started': 'Magsimula',
  'Remember me': 'Tandaan ako',
  'Forgot password?': 'Nakalimutan ang password?',
  'Save': 'I-save',
  'Saving...': 'Sine-save...',
  'Cancel': 'Kanselahin',
  'Delete': 'Burahin',
  'Close': 'Isara',
  'OK': 'OK',
  'Notice': 'Abiso',
  'View all': 'Tingnan lahat',
  'Today': 'Ngayon',
  'Today & upcoming': 'Ngayon at susunod',
  'Add Memory': 'Magdagdag ng Alaala',
  'Edit Memory': 'I-edit ang Alaala',
  'Delete memory': 'Burahin ang alaala',
  'Private to us': 'Pribado sa ating dalawa',
  'Title': 'Pamagat',
  'Date': 'Petsa',
  'Photos': 'Mga Larawan',
  'Videos': 'Mga Video',
  'All': 'Lahat',
  'Ideas': 'Mga Ideya',
  'Lists': 'Mga Listahan',
  'Class': 'Klase',
  'Personal': 'Personal',
  'Special': 'Espesyal',
  'Days Together': 'Mga Araw na Magkasama',
  'Invite your partner': 'Imbitahan ang kapareha',
  'Share this code privately': 'Ibahagi ang code nang pribado',
  'Private shared space': 'Pribadong espasyo para sa dalawa',
  'Only paired accounts have access':
      'Magkaparehang account lang ang may access',
  'New Messages': 'Mga Bagong Mensahe',
  'Message Previews': 'Preview ng Mensahe',
  'Plan Reminders': 'Mga Paalala sa Plano',
  'Class Reminders': 'Mga Paalala sa Klase',
  'Note Alerts': 'Mga Abiso sa Tala',
  'Shared Memories': 'Mga Ibinahaging Alaala',
  'App Updates': 'Mga Update ng App',
  'Our live map': 'Ang ating live map',
  'Share my location': 'Ibahagi ang lokasyon ko',
  'Stop sharing': 'Ihinto ang pagbabahagi',
  'App settings': 'Mga setting ng app',
  'Location settings': 'Mga setting ng lokasyon',
  'Little thoughts, shared with love': 'Maliliit na saloobin, may pagmamahal',
  'Moments worth keeping': 'Mga sandaling dapat ingatan',
};
