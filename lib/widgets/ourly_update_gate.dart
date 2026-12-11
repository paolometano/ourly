import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/ourly_updates.dart';

/// Lives below MaterialApp, independent of Firebase initialization and auth.
class OurlyUpdateGate extends StatefulWidget {
  const OurlyUpdateGate({
    super.key,
    required this.child,
    this.service,
    this.supportsApkUpdates,
  });
  final Widget child;
  final OurlyUpdateService? service;
  final bool? supportsApkUpdates;
  static final _manualRequests = ValueNotifier(0);
  static void requestCheck() => _manualRequests.value++;
  @override
  State<OurlyUpdateGate> createState() => _OurlyUpdateGateState();
}

class _OurlyUpdateGateState extends State<OurlyUpdateGate>
    with WidgetsBindingObserver {
  late final _service = widget.service ?? OurlyUpdateService();
  bool _presenting = false, _checking = false;
  bool get _supported =>
      widget.supportsApkUpdates ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    OurlyUpdateGate._manualRequests.addListener(_manual);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_check());
    });
  }

  void _manual() => unawaited(_check(manual: true));
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  @override
  void dispose() {
    OurlyUpdateGate._manualRequests.removeListener(_manual);
    WidgetsBinding.instance.removeObserver(this);
    _service.cancelCheck();
    _service.cancelDownload();
    super.dispose();
  }

  Future<void> _notice(String text) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Ourly updates'),
      content: Text(text),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Future<void> _check({bool manual = false}) async {
    if (!_supported) {
      if (manual && mounted)
        await _notice('APK updates are available on Android.');
      return;
    }
    if (_checking || _presenting) return;
    _checking = true;
    try {
      final check = await _service.check(manual: manual);
      if (!mounted || check == null) return;
      final release = check.release;
      if (release == null || !release.newerThan(check.installed.build)) {
        if (manual)
          await _notice(
            release == null
                ? 'No release is published yet.'
                : 'You are up to date (${check.installed.version}, build ${check.installed.build}).',
          );
        return;
      }
      if (release.minAndroidSdk > check.installed.sdk) {
        if (manual)
          await _notice(
            'A newer version needs a newer Android version. Your current app remains available.',
          );
        return;
      }
      if (!manual && !release.mandatoryFor(check.installed.build)) {
        final wasDismissed = await _service.dismissed(release);
        if (!mounted || wasDismissed) return;
      }
      if (!mounted) return;
      _presenting = true;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(service: _service, check: check),
      );
      if (!release.mandatoryFor(check.installed.build))
        await _service.dismiss(release);
    } catch (error) {
      // An unavailable/unconfigured release service never gates login.
      debugPrint('Ourly update check failed: $error');
      if (manual && mounted) await _notice('$error');
    } finally {
      _checking = false;
      _presenting = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.service, required this.check});
  final OurlyUpdateService service;
  final UpdateCheck check;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late var _check = widget.check;
  bool _busy = false, _installing = false, _allowBrowserFallback = false;
  bool _browserOpened = false;
  int _received = 0;
  int? _total;
  String? _error;
  OurlyRelease get _release => _check.release!;
  bool get _mandatory => _release.mandatoryFor(_check.installed.build);

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _installing = false;
      _error = null;
      _allowBrowserFallback = false;
      _browserOpened = false;
      _received = 0;
      _total = null;
    });
    try {
      final installed = await widget.service.downloadAndInstall(
        _release,
        (bytes, total) {
          if (mounted)
            setState(() {
              _received = bytes;
              _total = total;
            });
        },
        onInstalling: () {
          if (mounted) setState(() => _installing = true);
        },
      );
      if (mounted && installed) {
        Navigator.pop(context);
      } else if (mounted) {
        setState(() {
          _error = 'Installation was canceled. Your current version and data are unchanged; you can retry.';
        });
      }
    } catch (error) {
      if (mounted)
        setState(() {
          _error = '$error';
          _allowBrowserFallback =
              error is UpdateFailure && error.allowBrowserFallback;
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryCheck() async {
    setState(() {
      _busy = true;
      _error = null;
      _allowBrowserFallback = false;
    });
    try {
      final next = await widget.service.check(manual: true);
      if (!mounted || next == null) return;
      if (next.release == null ||
          !next.release!.newerThan(next.installed.build) ||
          next.release!.minAndroidSdk > next.installed.sdk) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _check = next;
        _error =
            'Still running ${next.installed.version} (build ${next.installed.build}). You can retry the download.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openInBrowser() async {
    try {
      await widget.service.openDownloadInBrowser(_release);
      if (mounted)
        setState(() {
          _browserOpened = true;
          _allowBrowserFallback = false;
        });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_mandatory && !_busy,
    child: AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: Icon(
        Icons.system_update_rounded,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        _mandatory ? 'Ourly update required' : 'A new Ourly is ready',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Latest: ${_release.version} (build ${_release.build})'),
            Text(
              'Installed: ${_check.installed.version} (build ${_check.installed.build})',
            ),
            const SizedBox(height: 12),
            Text(_release.notes),
            if (_mandatory)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'The publisher explicitly requires this update for your installed build. Your data stays in place.',
                ),
              ),
            if (_busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _total == null || _total == 0
                    ? null
                    : (_received / _total!).clamp(0, 1),
              ),
              Text(
                '${(_received / 1048576).toStringAsFixed(1)} MB received. Verifying before installation.',
              ),
              if (_installing)
                const Text('Follow Android’s installer prompts to continue.'),
            ],
            if (_browserOpened)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'The APK link opened in your browser. Browser downloads are not verified by Ourly. Open the downloaded APK yourself and continue only if Android confirms it is a valid update to Ourly.',
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (_busy && !_installing)
          TextButton(
            onPressed: widget.service.cancelDownload,
            child: const Text('Cancel download'),
          ),
        if (!_busy && !_mandatory)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Later'),
          ),
        if (!_busy && _mandatory)
          TextButton(onPressed: _retryCheck, child: const Text('Check again')),
        if (!_busy && _allowBrowserFallback)
          TextButton(
            onPressed: _openInBrowser,
            child: const Text('Open in browser'),
          ),
        if (!_busy)
          FilledButton(onPressed: _download, child: const Text('Update Now')),
      ],
    ),
  );
}
