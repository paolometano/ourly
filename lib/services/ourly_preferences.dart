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
  List<String> recentEmojis = [];
  Set<String> favoriteEmojis = {};
  String chatTheme = 'ourly';
  String? chatWallpaperPath;
  double chatWallpaperDim = 0.0;
  double chatWallpaperBlur = 0.0;
  String chatFontFamily = 'system';
  final Map<String, bool> notifications = {};
  Set<int> reminderLeadMinutes = {1440};
  static const chatThemes = {
    'ourly': Color(0xFFFFDDE9),
    'lavender': Color(0xFFE7E1FF),
    'ocean': Color(0xFFDDF2FF),
    'mint': Color(0xFFDDF6E9),
    'sunset': Color(0xFFFFE5D6),
  };

  bool get isDark =>
      themeMode == ThemeMode.dark ||
      (themeMode == ThemeMode.system &&
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              Brightness.dark);

  Color get chatAccentColor => switch (chatTheme) {
    'lavender' => const Color(0xFF6651C2),
    'ocean' => const Color(0xFF236B9A),
    'mint' => const Color(0xFF1A7650),
    'sunset' => const Color(0xFFA84A21),
    _ => const Color(0xFFB82F62),
  };

  Color backgroundFor(bool dark) => switch ((chatTheme, dark)) {
    ('lavender', false) => const Color(0xFFF8F6FF),
    ('lavender', true) => const Color(0xFF191622),
    ('ocean', false) => const Color(0xFFF2F8FC),
    ('ocean', true) => const Color(0xFF131C24),
    ('mint', false) => const Color(0xFFF3FAF6),
    ('mint', true) => const Color(0xFF142019),
    ('sunset', false) => const Color(0xFFFFF7F2),
    ('sunset', true) => const Color(0xFF241912),
    (_, false) => const Color(0xFFFFF5F8),
    (_, true) => const Color(0xFF1B151D),
  };
  Color get appBackgroundColor => backgroundFor(isDark);

  Color surfaceFor(bool dark) => switch (chatTheme) {
    'lavender' => dark ? const Color(0xFF292436) : const Color(0xFFFFFFFF),
    'ocean' => dark ? const Color(0xFF202D37) : const Color(0xFFFFFFFF),
    'mint' => dark ? const Color(0xFF223128) : const Color(0xFFFFFFFF),
    'sunset' => dark ? const Color(0xFF34251D) : const Color(0xFFFFFFFF),
    _ => dark ? const Color(0xFF2B222D) : const Color(0xFFFFFFFF),
  };
  Color get appSurfaceColor => surfaceFor(isDark);

  Color textFor(bool dark) =>
      dark ? const Color(0xFFF8EDF3) : const Color(0xFF2E2434);
  Color get appTextColor => textFor(isDark);
  Color mutedFor(bool dark) =>
      dark ? const Color(0xFFC4B5C0) : const Color(0xFF746975);
  Color get appMutedColor => mutedFor(isDark);

  Color sentBubbleFor(bool dark) => switch (chatTheme) {
    'lavender' => dark ? const Color(0xFF493D69) : const Color(0xFFE7E1FF),
    'ocean' => dark ? const Color(0xFF29445A) : const Color(0xFFDDF2FF),
    'mint' => dark ? const Color(0xFF294A38) : const Color(0xFFDDF6E9),
    'sunset' => dark ? const Color(0xFF593A2C) : const Color(0xFFFFE5D6),
    _ => dark ? const Color(0xFF553045) : const Color(0xFFFFDDE9),
  };
  Color get chatSentBubbleColor => sentBubbleFor(isDark);
  Color receivedBubbleFor(bool dark) => switch (chatTheme) {
    'lavender' => dark ? const Color(0xFF302A40) : const Color(0xFFF2EFFF),
    'ocean' => dark ? const Color(0xFF253540) : const Color(0xFFEAF6FC),
    'mint' => dark ? const Color(0xFF26382E) : const Color(0xFFEAF7F0),
    'sunset' => dark ? const Color(0xFF3B2A21) : const Color(0xFFFFF0E8),
    _ => dark ? const Color(0xFF382833) : const Color(0xFFFFF0F5),
  };
  Color get chatReceivedBubbleColor => receivedBubbleFor(isDark);
  Color get chatBubbleTextColor => appTextColor;

  static const notificationNames = [
    'New Messages',
    'Message Previews',
    'Plan Reminders',
    'Class Reminders',
    'Note Alerts',
    'Shared Memories',
    'Home Departure Alerts',
    'Streak Alerts',
    'Special Date Reminders',
    'Milestone Reminders',
    'App Updates',
  ];

  Color get surface => appSurfaceColor;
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

  String _chatKey(String uid, String coupleId, String setting) =>
      'chat.$uid.$coupleId.$setting';

  Future<void> loadChatAppearance(String userId, String coupleId) async {
    final storage = _storage ?? await SharedPreferences.getInstance();
    _storage = storage;
    final globalTheme = storage.getString('appTheme.$userId');
    final legacyTheme = storage.getString(_chatKey(userId, coupleId, 'theme'));
    if (chatThemes.containsKey(globalTheme)) {
      chatTheme = globalTheme!;
    } else if (chatThemes.containsKey(legacyTheme)) {
      chatTheme = legacyTheme!;
      await storage.setString('appTheme.$userId', chatTheme);
    } else {
      chatTheme = 'ourly';
      await storage.setString('appTheme.$userId', chatTheme);
    }
    chatWallpaperPath = storage.getString(
      _chatKey(userId, coupleId, 'wallpaper'),
    );
    chatWallpaperDim =
        storage.getDouble(_chatKey(userId, coupleId, 'dim')) ?? 0;
    chatWallpaperBlur =
        storage.getDouble(_chatKey(userId, coupleId, 'blur')) ?? 0;
    chatFontFamily =
        storage.getString(_chatKey(userId, coupleId, 'font')) ?? 'system';
    notifyListeners();
  }

  Future<void> setChatTheme(
    String userId,
    String coupleId,
    String value,
  ) async {
    if (!chatThemes.containsKey(value)) {
      throw ArgumentError.value(value, 'value', 'Unknown chat theme');
    }
    chatTheme = value;
    notifyListeners();
    await _storage?.setString('appTheme.$userId', value);
  }

  Future<void> setChatWallpaper(
    String userId,
    String coupleId,
    String? path,
  ) async {
    chatWallpaperPath = path;
    notifyListeners();
    final key = _chatKey(userId, coupleId, 'wallpaper');
    if (path == null) {
      await _storage?.remove(key);
    } else {
      await _storage?.setString(key, path);
    }
  }

  Future<void> setChatWallpaperEffects(
    String userId,
    String coupleId, {
    required double dim,
    required double blur,
  }) async {
    chatWallpaperDim = dim.clamp(0, 0.7).toDouble();
    chatWallpaperBlur = blur.clamp(0, 12).toDouble();
    notifyListeners();
    await _storage?.setDouble(
      _chatKey(userId, coupleId, 'dim'),
      chatWallpaperDim,
    );
    await _storage?.setDouble(
      _chatKey(userId, coupleId, 'blur'),
      chatWallpaperBlur,
    );
  }

  Future<void> setChatFont(String userId, String coupleId, String value) async {
    if (!['system', 'serif', 'rounded', 'monospace'].contains(value)) {
      throw ArgumentError.value(value, 'value', 'Unknown chat font');
    }
    chatFontFamily = value;
    notifyListeners();
    await _storage?.setString(_chatKey(userId, coupleId, 'font'), value);
  }

  Future<void> resetChatAppearance(String userId, String coupleId) async {
    for (final setting in ['wallpaper', 'dim', 'blur', 'font']) {
      await _storage?.remove(_chatKey(userId, coupleId, setting));
    }
    await _storage?.setString('appTheme.$userId', 'ourly');
    await _storage?.remove(_chatKey(userId, coupleId, 'theme'));
    chatTheme = 'ourly';
    chatWallpaperPath = null;
    chatWallpaperDim = 0;
    chatWallpaperBlur = 0;
    chatFontFamily = 'system';
    notifyListeners();
  }

  void loadUser(String? value) {
    uid = value;
    notifications.clear();
    reminderLeadMinutes = {1440};
    recentEmojis = [];
    favoriteEmojis = {};
    final savedTheme = value == null
        ? null
        : _storage?.getString('appTheme.$value');
    chatTheme = chatThemes.containsKey(savedTheme) ? savedTheme! : 'ourly';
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
    final savedLeads = value == null
        ? null
        : _storage?.getStringList('reminderLeads.$value');
    if (savedLeads != null) {
      final parsed = savedLeads
          .map(int.tryParse)
          .whereType<int>()
          .where((value) => const [0, 60, 1440, 10080].contains(value))
          .toSet();
      if (parsed.isNotEmpty) reminderLeadMinutes = parsed;
    }
    if (value != null) {
      recentEmojis = _readEmojiList(
        _storage?.getStringList('emoji.$value.recent'),
      );
      favoriteEmojis = _readEmojiList(
        _storage?.getStringList('emoji.$value.favorites'),
      ).toSet();
    }
    notifyListeners();
  }

  List<String> _readEmojiList(List<String>? values) =>
      (values ?? []).where((emoji) => emoji.runes.length <= 8).toList();

  Future<void> addRecentEmoji(String userId, String emoji) async {
    recentEmojis = [
      emoji,
      ...recentEmojis.where((value) => value != emoji),
    ].take(24).toList();
    notifyListeners();
    await _storage?.setStringList('emoji.$userId.recent', recentEmojis);
  }

  Future<void> toggleFavoriteEmoji(String userId, String emoji) async {
    if (!favoriteEmojis.add(emoji)) favoriteEmojis.remove(emoji);
    notifyListeners();
    await _storage?.setStringList(
      'emoji.$userId.favorites',
      favoriteEmojis.toList(),
    );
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

  Future<void> toggleReminderLead(int minutes) async {
    if (!const [0, 60, 1440, 10080].contains(minutes)) return;
    if (!reminderLeadMinutes.add(minutes)) reminderLeadMinutes.remove(minutes);
    if (reminderLeadMinutes.isEmpty) reminderLeadMinutes.add(1440);
    notifyListeners();
    if (uid != null) {
      await _storage?.setStringList(
        'reminderLeads.$uid',
        reminderLeadMinutes.map((value) => '$value').toList(),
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
  'Streak Alerts': 'Mga Abiso sa Streak',
  'App Updates': 'Mga Update ng App',
  'Our live map': 'Ang ating live map',
  'Share my location': 'Ibahagi ang lokasyon ko',
  'Stop sharing': 'Ihinto ang pagbabahagi',
  'App settings': 'Mga setting ng app',
  'Location settings': 'Mga setting ng lokasyon',
  'Little thoughts, shared with love': 'Maliliit na saloobin, may pagmamahal',
  'Moments worth keeping': 'Mga sandaling dapat ingatan',
};
