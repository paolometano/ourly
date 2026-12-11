import 'dart:convert';
import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:our_app/services/ourly_updates.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const installed = InstalledOurly('1.0.3', 4, 'com.example.our_app', 36);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Map<String, dynamic> metadata() => {
    'latest_version': '1.0.5',
    'latest_build': 6,
    'minimum_supported_build': 0,
    'apk_url': 'https://drive.google.com/file/d/fixture_apk/view',
    'sha256': 'a' * 64,
    'release_notes': 'Test fixture only',
  };
  OurlyRelease release(Map<String, dynamic> data) =>
      OurlyRelease.parse(data, installed.packageName)!;
  OurlyUpdateService checker(http.Client client, {DateTime Function()? now}) =>
      OurlyUpdateService(
        manifestUrl: 'https://release.example.test/release.json',
        clientFactory: () => client,
        readInstalled: () async => installed,
        now: now,
      );

  test(
    'build numbers drive comparisons; lower or equal builds never update',
    () {
      final value = release(metadata());
      expect(value.newerThan(4), isTrue);
      expect(value.newerThan(6), isFalse);
      expect(value.newerThan(7), isFalse);
      expect(value.mandatoryFor(4), isFalse);
    },
  );
  test(
    'mandatory updates require the explicit flag and a build below the floor',
    () {
      final data = metadata()..['minimum_supported_build'] = 5;
      expect(release(data).mandatoryFor(4), isFalse);
      data['required'] = true;
      expect(release(data).mandatoryFor(4), isTrue);
      expect(release(data).mandatoryFor(5), isFalse);
    },
  );
  test(
    'rejects malformed manifests, wrong app, invalid hashes and folder links',
    () {
      for (final change in [
        {'latest_build': '6'},
        {'latest_build': -1},
        {'minimum_supported_build': 7},
        {'required': 'true'},
        {'sha256': 'placeholder'},
        {'application_id': 'other.app'},
        {'apk_url': 'http://drive.google.com/file/d/fixture/view'},
        {'apk_url': 'https://drive.google.com/drive/folders/fixture'},
        {'apk_url': 'https://untrusted.example.test/app.apk'},
        {
          'apk_url':
              'https://user:password@drive.google.com/file/d/fixture/view',
        },
      ]) {
        expect(
          () => release({...metadata(), ...change}),
          throwsA(isA<UpdateFailure>()),
        );
      }
      expect(
        OurlyRelease.parse({'enabled': false}, installed.packageName),
        isNull,
      );
    },
  );
  test(
    'specific Drive file links normalize to the tested confirmation endpoint',
    () {
      final uri = driveApkUrl(
        'https://drive.google.com/file/d/fixture_apk/view?usp=sharing',
      );
      expect(uri.host, 'drive.usercontent.google.com');
      expect(uri.queryParameters['id'], 'fixture_apk');
      expect(uri.queryParameters['confirm'], 't');
    },
  );
  test('optional dismissal persists across update-service restarts', () async {
    final service = checker(
      MockClient((_) async => http.Response(jsonEncode(metadata()), 200)),
    );
    final result = (await service.check())!;
    expect(result.installed.build, 4);
    expect(result.release!.build, 6);
    await service.dismiss(result.release!);
    expect(
      await checker(MockClient((_) async => http.Response('', 500)))
          .dismissed(release(metadata())),
      isTrue,
    );
    expect(
      await service.dismissed(release({...metadata(), 'latest_build': 7})),
      isFalse,
    );
  });
  test('rate limits automatic checks, coalesces requests and permits manual checks', () async {
    var now = DateTime.utc(2026, 10, 21);
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(jsonEncode(metadata()), 200);
    });
    final service = checker(client, now: () => now);
    final results = await Future.wait([service.check(), service.check()]);
    expect(results.every((value) => value != null), isTrue);
    expect(calls, 1);
    expect(await service.check(), isNull);
    await service.check(manual: true);
    expect(calls, 2);
    now = now.add(const Duration(hours: 6));
    await service.check();
    expect(calls, 3);
  });
  test(
    'offline failures back off two minutes and manual checks still retry',
    () async {
      var now = DateTime.utc(2026);
      final service = checker(
        MockClient((_) async => throw const SocketException('offline')),
        now: () => now,
      );
      await expectLater(service.check(), throwsA(isA<UpdateFailure>()));
      expect(await service.check(), isNull);
      now = now.add(const Duration(minutes: 2));
      await expectLater(service.check(), throwsA(isA<UpdateFailure>()));
      await expectLater(
        service.check(manual: true),
        throwsA(isA<UpdateFailure>()),
      );
    },
  );
  test('HTTP errors, HTML metadata, oversized metadata and insecure redirects fail safely', () async {
    for (final response in [
      http.Response('Unavailable', 503),
      http.Response('<html>Drive login</html>', 200),
      http.Response('x' * 32769, 200),
      http.Response(
        '',
        302,
        headers: {'location': 'http://release.example.test/release.json'},
      ),
    ]) {
      await expectLater(
        checker(MockClient((_) async => response)).check(),
        throwsA(isA<UpdateFailure>()),
      );
    }
  });

  group('verified APK download pipeline', () {
    late Directory temporary;
    final fixture = [
      0x50,
      0x4b,
      3,
      4,
      ...utf8.encode('synthetic test bytes; not a real APK'),
    ];
    var inspections = 0, installations = 0, installerOpened = false;
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('ourly-update-test-');
      inspections = installations = 0;
      installerOpened = false;
    });
    tearDown(() async {
      final folder = Directory('${temporary.path}/ourly_updates');
      if (await folder.exists()) {
        expect(await folder.list().toList(), isEmpty);
        await folder.delete();
      }
      await temporary.delete();
    });
    Future<OurlyRelease> fixtureRelease({String? hash}) async {
      final digest = (await const DartSha256().hash(fixture)).bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      return release({...metadata(), 'sha256': hash ?? digest});
    }

    OurlyUpdateService downloader(
      List<int> bytes, {
      String type = 'application/octet-stream',
      int status = 200,
      Future<bool> Function(File, OurlyRelease)? install,
      Future<void> Function(File, OurlyRelease)? inspect,
    }) => OurlyUpdateService(
      clientFactory: () => MockClient(
        (_) async =>
            http.Response.bytes(bytes, status, headers: {'content-type': type}),
      ),
      temporaryDirectory: () async => temporary,
      inspectApk:
          inspect ??
          (file, _) async {
            expect(await file.readAsBytes(), fixture);
            inspections++;
          },
      installApk:
          install ??
          (file, _) async {
            expect(inspections, 1);
            installations++;
            return true;
          },
    );

    test('hash is verified before native inspection or installation; temp data is removed', () async {
      final result = await downloader(fixture).downloadAndInstall(
        await fixtureRelease(),
        (_, _) {},
        onInstalling: () => installerOpened = true,
      );
      expect(result, isTrue);
      expect(inspections, 1);
      expect(installations, 1);
      expect(installerOpened, isTrue);
    });
    test(
      'hash mismatch never reaches Android installation or inspection',
      () async {
        await expectLater(
          downloader(
            fixture,
          ).downloadAndInstall(await fixtureRelease(hash: 'b' * 64), (_, _) {}),
          throwsA(
            predicate(
              (error) => error is UpdateFailure && !error.allowBrowserFallback,
            ),
          ),
        );
        expect(inspections, 0);
        expect(installations, 0);
      },
    );
    test(
      'Drive access failures allow only a manual browser fallback',
      () async {
        await expectLater(
          downloader(
            utf8.encode('Drive file is unavailable'),
            status: 403,
          ).downloadAndInstall(await fixtureRelease(), (_, _) {}),
          throwsA(
            predicate(
              (error) => error is UpdateFailure && error.allowBrowserFallback,
            ),
          ),
        );
        expect(inspections, 0);
        expect(installations, 0);
      },
    );
    test(
      'Drive confirmation/auth/quota HTML cannot be installed as an APK',
      () async {
        for (final type in ['text/html', 'application/octet-stream']) {
          await expectLater(
            downloader(
              utf8.encode('<html>Sign in or confirm download</html>'),
              type: type,
            ).downloadAndInstall(await fixtureRelease(), (_, _) {}),
            throwsA(
              predicate(
                (error) => error is UpdateFailure && error.allowBrowserFallback,
              ),
            ),
          );
        }
        expect(inspections, 0);
        expect(installations, 0);
      },
    );
    test('cancelled download does not install any APK', () async {
      final service = downloader(fixture);
      await expectLater(
        service.downloadAndInstall(
          await fixtureRelease(),
          (_, _) => service.cancelDownload(),
        ),
        throwsA(isA<UpdateFailure>()),
      );
      expect(inspections, 0);
      expect(installations, 0);
    });
    test(
      'cancelling Android installation is not reported as success',
      () async {
        expect(
          await downloader(
            fixture,
            install: (_, _) async => false,
          ).downloadAndInstall(await fixtureRelease(), (_, _) {}),
          isFalse,
        );
      },
    );
    test('Android package or certificate failure blocks installation and gives its reason', () async {
      final service = downloader(
        fixture,
        inspect: (_, _) async => throw PlatformException(
          code: 'invalid_apk',
          message: 'Signing certificate mismatch',
        ),
      );
      await expectLater(
        service.downloadAndInstall(await fixtureRelease(), (_, _) {}),
        throwsA(
          predicate(
            (e) => e.toString().contains('Signing certificate mismatch'),
          ),
        ),
      );
      expect(installations, 0);
    });
  });
}
