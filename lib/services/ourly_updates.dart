import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const ourlyManifestUrl = String.fromEnvironment(
  'OURLY_RELEASE_MANIFEST_URL',
  defaultValue: 'https://ourly-fefb7.web.app/release.json',
);

class UpdateFailure implements Exception {
  const UpdateFailure(this.message, {this.allowBrowserFallback = false});
  final String message;
  final bool allowBrowserFallback;
  @override
  String toString() => message;
}

Uri updateHttpsUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const UpdateFailure('Release links must be public HTTPS URLs.');
  }
  return uri;
}

/// Only an explicit file ID is normalized. Folder HTML is never fetched/parsed.
Uri driveApkUrl(String value) {
  final uri = updateHttpsUrl(value);
  if (uri.host == 'drive.google.com') {
    if (uri.path.contains('/folders/')) {
      throw const UpdateFailure(
        'The release link is a Drive folder, not an APK file.',
      );
    }
    final match = RegExp(r'^/file/d/([A-Za-z0-9_-]+)(?:/.*)?$')
        .firstMatch(uri.path);
    final id = match?.group(1) ?? uri.queryParameters['id'];
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
      throw const UpdateFailure(
        'The release needs a public link to a specific APK.',
      );
    }
    return Uri.https('drive.usercontent.google.com', '/download', {
      'export': 'download',
      'id': id,
      'confirm': 't',
    });
  }
  if (uri.host != 'drive.usercontent.google.com' &&
      !uri.host.endsWith('.googleusercontent.com')) {
    throw const UpdateFailure(
      'APK storage must use the configured public Google Drive file.',
    );
  }
  return uri;
}

class OurlyRelease {
  const OurlyRelease({
    required this.version,
    required this.build,
    required this.minimumBuild,
    required this.requiredUpdate,
    required this.apkUrl,
    required this.sha256,
    required this.notes,
    required this.minAndroidSdk,
  });
  final String version, sha256, notes;
  final int build, minimumBuild, minAndroidSdk;
  final bool requiredUpdate;
  final Uri apkUrl;

  static OurlyRelease? parse(Map<String, dynamic> data, String packageName) {
    if (data['enabled'] == false) return null;
    final version = data['latest_version'];
    final build = data['latest_build'];
    final minimum = data['minimum_supported_build'] ?? 0;
    final required = data['required'] ?? false;
    final sdk = data['min_android_sdk'] ?? 23;
    final hash = data['sha256'];
    final notes = data['release_notes'];
    if (version is! String ||
        !RegExp(r'^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$').hasMatch(version) ||
        version.length > 80 ||
        build is! int ||
        build <= 0 ||
        build > 2100000000 ||
        minimum is! int ||
        minimum < 0 ||
        minimum > build ||
        required is! bool ||
        (required && minimum == 0) ||
        sdk is! int ||
        sdk < 23 ||
        sdk > 100 ||
        hash is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash) ||
        notes is! String ||
        notes.length > 8000 ||
        data['apk_url'] is! String ||
        (data['application_id'] != null &&
            data['application_id'] != packageName)) {
      throw const UpdateFailure(
        'Release metadata is invalid or belongs to another app.',
      );
    }
    return OurlyRelease(
      version: version,
      build: build,
      minimumBuild: minimum,
      requiredUpdate: required,
      apkUrl: driveApkUrl(data['apk_url'] as String),
      sha256: hash.toLowerCase(),
      notes: notes,
      minAndroidSdk: sdk,
    );
  }

  bool newerThan(int installedBuild) => build > installedBuild;
  bool mandatoryFor(int installedBuild) =>
      requiredUpdate && installedBuild < minimumBuild;
  String get identity => '$build:$sha256';
}

class InstalledOurly {
  const InstalledOurly(this.version, this.build, this.packageName, this.sdk);
  final String version, packageName;
  final int build, sdk;
}

class UpdateCheck {
  const UpdateCheck(this.installed, this.release);
  final InstalledOurly installed;
  final OurlyRelease? release;
}

/// Network/plugin dependencies are injectable for offline and failure tests.
class OurlyUpdateService {
  OurlyUpdateService({
    this.manifestUrl = ourlyManifestUrl,
    http.Client Function()? clientFactory,
    Future<InstalledOurly> Function()? readInstalled,
    Future<Directory> Function()? temporaryDirectory,
    Future<void> Function(File, OurlyRelease)? inspectApk,
    Future<bool> Function(File, OurlyRelease)? installApk,
    DateTime Function()? now,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _readInstalled = readInstalled ?? _installed,
       _directory = temporaryDirectory ?? getTemporaryDirectory,
       _inspect = inspectApk ?? _inspectArchive,
       _install = installApk ?? _installArchive,
       _now = now ?? DateTime.now;

  final String manifestUrl;
  final http.Client Function() _clientFactory;
  final Future<InstalledOurly> Function() _readInstalled;
  final Future<Directory> Function() _directory;
  final Future<void> Function(File, OurlyRelease) _inspect;
  final Future<bool> Function(File, OurlyRelease) _install;
  final DateTime Function() _now;
  static const _channel = MethodChannel('ourly/apk_updates');
  DateTime? _lastAttempt;
  bool _lastFailed = false;
  Future<UpdateCheck?>? _checking;
  http.Client? _checkClient;
  final _dismissed = <String>{};
  http.Client? _downloadClient;
  bool _cancelled = false;
  bool _installing = false;

  bool get installing => _installing;

  void cancelCheck() {
    _checkClient?.close();
  }

  static Future<InstalledOurly> _installed() async {
    final info = await PackageInfo.fromPlatform();
    final sdk = await _channel.invokeMethod<int>('androidSdk');
    final build = int.tryParse(info.buildNumber);
    if (build == null || sdk == null)
      throw const UpdateFailure('Unable to read this installation’s version.');
    return InstalledOurly(info.version, build, info.packageName, sdk);
  }

  static Future<void> _inspectArchive(File file, OurlyRelease release) async {
    await _channel.invokeMethod<void>('inspectApk', {
      'path': file.path,
      'build': release.build,
    });
  }

  static Future<bool> _installArchive(File file, OurlyRelease release) async =>
      await _channel.invokeMethod<bool>('installApk', {
        'path': file.path,
        'build': release.build,
      }) ??
      false;

  static Future<void> openDownloads() =>
      _channel.invokeMethod<void>('openDownloads');

  Future<bool> dismissed(OurlyRelease release) async {
    if (_dismissed.contains(release.identity)) return true;
    final preferences = await SharedPreferences.getInstance();
    final dismissed =
        preferences.getString('ourly.dismissed_release') == release.identity;
    if (dismissed) _dismissed.add(release.identity);
    return dismissed;
  }

  Future<void> dismiss(OurlyRelease release) async {
    _dismissed.add(release.identity);
    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setString(
      'ourly.dismissed_release',
      release.identity,
    );
    if (!saved) {
      throw const UpdateFailure('Unable to save the update reminder choice.');
    }
  }

  Future<void> openDownloadInBrowser(OurlyRelease release) async {
    if (!await launchUrl(
      release.apkUrl,
      mode: LaunchMode.externalApplication,
    )) {
      throw const UpdateFailure('Unable to open the APK link in a browser.');
    }
  }

  Future<UpdateCheck?> check({bool manual = false}) {
    if (_checking != null) return _checking!;
    if (!manual &&
        _lastAttempt != null &&
        _now().difference(_lastAttempt!) <
            (_lastFailed
                ? const Duration(minutes: 2)
                : const Duration(hours: 6))) {
      return Future.value(null);
    }
    _lastAttempt = _now();
    final pending = _check().then<UpdateCheck>(
      (result) {
        _lastFailed = false;
        return result;
      },
      onError: (Object error, StackTrace stack) {
        _lastFailed = true;
        Error.throwWithStackTrace(error, stack);
      },
    );
    _checking = pending;
    return pending.whenComplete(() => _checking = null);
  }

  Future<UpdateCheck> _check() async {
    if (manifestUrl.isEmpty)
      throw const UpdateFailure('Update checking is not configured yet.');
    final client = _clientFactory();
    _checkClient = client;
    try {
      return await (() async {
        final installed = await _readInstalled();
        final response = await _get(client, updateHttpsUrl(manifestUrl));
        if (response.statusCode != 200)
          throw const UpdateFailure(
            'The release server is unavailable. Try again later.',
          );
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 10),
        )) {
          bytes.addAll(chunk);
          if (bytes.length > 32768)
            throw const UpdateFailure('Release metadata is too large.');
        }
        final value = jsonDecode(utf8.decode(bytes));
        if (value is! Map<String, dynamic>)
          throw const UpdateFailure(
            'The release server returned invalid metadata.',
          );
        final release = OurlyRelease.parse(value, installed.packageName);
        return UpdateCheck(installed, release);
      })().timeout(const Duration(seconds: 15));
    } on UpdateFailure {
      rethrow;
    } on PlatformException catch (error) {
      throw UpdateFailure(
        error.message ?? 'Android could not validate or install this APK.',
      );
    } catch (_) {
      throw const UpdateFailure(
        'Unable to check for updates. Check your connection and retry.',
      );
    } finally {
      if (identical(_checkClient, client)) _checkClient = null;
      client.close();
    }
  }

  Future<http.StreamedResponse> _get(http.Client client, Uri uri) async {
    for (var redirects = 0; redirects <= 5; redirects++) {
      updateHttpsUrl(uri.toString());
      final request = http.Request('GET', uri)..followRedirects = false;
      request.headers['Cache-Control'] = 'no-cache';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      if (![301, 302, 303, 307, 308].contains(response.statusCode))
        return response;
      final location = response.headers['location'];
      await response.stream.listen((_) {}).cancel();
      if (location == null) break;
      uri = uri.resolve(location);
    }
    throw const UpdateFailure('The download link redirected too many times.');
  }

  void cancelDownload() {
    if (_downloadClient == null) return;
    _cancelled = true;
    _downloadClient?.close();
  }

  /// Only bytes checked by SHA-256 and Android's package/certificate parser
  /// reach the system package installer.
  Future<bool> downloadAndInstall(
    OurlyRelease release,
    void Function(int, int?) progress, {
    void Function()? onInstalling,
  }) async {
    if (_downloadClient != null)
      throw const UpdateFailure('An update download is already running.');
    _cancelled = false;
    final client = _clientFactory();
    _downloadClient = client;
    File? file;
    IOSink? output;
    try {
      final root = await _directory();
      final folder = Directory('${root.path}/ourly_updates');
      await folder.create(recursive: true);
      file = File('${folder.path}/release-${release.build}.apk');
      final response = await _get(client, release.apkUrl);
      final type = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (response.statusCode != 200 ||
          ![
            'application/vnd.android.package-archive',
            'application/octet-stream',
            'application/zip',
            'binary/octet-stream',
          ].contains(type)) {
        throw const UpdateFailure(
          'Drive did not return an APK. The file may need public sharing, download confirmation, or a quota reset. Ask for a working public APK link, then retry.',
          allowBrowserFallback: true,
        );
      }
      const maxSize = 512 * 1024 * 1024;
      final total = response.contentLength;
      if (total != null && (total <= 0 || total > maxSize))
        throw const UpdateFailure('The APK download size is invalid.');
      output = file.openWrite();
      final hash = const DartSha256().newHashSink();
      var received = 0;
      final prefix = <int>[];
      final deadline = _now().add(const Duration(minutes: 10));
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        if (_cancelled) throw const UpdateFailure('Download cancelled.');
        if (_now().isAfter(deadline))
          throw const UpdateFailure(
            'The APK download timed out. Please retry.',
          );
        received += chunk.length;
        if (received > maxSize)
          throw const UpdateFailure('The APK download is too large.');
        for (final byte in chunk) {
          if (prefix.length == 4) break;
          prefix.add(byte);
        }
        if (prefix.length == 4 &&
            (prefix[0] != 0x50 ||
                prefix[1] != 0x4b ||
                prefix[2] != 3 ||
                prefix[3] != 4)) {
          throw UpdateFailure(
            'The download is a webpage or invalid file, not an APK.',
            allowBrowserFallback: prefix.first == 0x3c,
          );
        }
        output.add(chunk);
        hash.add(chunk);
        // Back-pressure avoids buffering a whole APK while storage is slow.
        await output.flush();
        progress(received, total);
      }
      await output.close();
      output = null;
      hash.close();
      final digest = (await hash.hash()).bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      if (_cancelled) throw const UpdateFailure('Download cancelled.');
      if (prefix.length != 4 ||
          (total != null && total != received) ||
          digest != release.sha256) {
        throw const UpdateFailure(
          'APK verification failed. Nothing was saved or installed. Please retry or contact the release publisher.',
        );
      }
      await _inspect(file, release);
      if (_cancelled) throw const UpdateFailure('Download cancelled.');
      client.close();
      _downloadClient = null;
      _installing = true;
      onInstalling?.call();
      return await _install(file, release);
    } on UpdateFailure {
      rethrow;
    } on PlatformException catch (error) {
      throw UpdateFailure(
        error.message ?? 'Android could not validate or save this APK.',
      );
    } catch (_) {
      throw UpdateFailure(
        _cancelled ? 'Download cancelled.' : 'Unable to download or save the APK. Check your connection and available storage, then retry.',
      );
    } finally {
      client.close();
      _downloadClient = null;
      _installing = false;
      try {
        await output?.close();
      } catch (_) {}
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}
