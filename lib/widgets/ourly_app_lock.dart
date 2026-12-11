import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ourly_app_lock.dart';

class OurlyAppLockGate extends StatefulWidget {
  const OurlyAppLockGate({super.key, required this.child, this.appLock});
  final Widget child;
  final OurlyAppLock? appLock;

  @override
  State<OurlyAppLockGate> createState() => _OurlyAppLockGateState();
}

class _OurlyAppLockGateState extends State<OurlyAppLockGate>
    with WidgetsBindingObserver {
  OurlyAppLock get _lock => widget.appLock ?? OurlyAppLock.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestUnlock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lock.handleLifecycle(state);
    if (state == AppLifecycleState.resumed) _requestUnlock();
  }

  void _requestUnlock() {
    if (mounted && _lock.locked && !_lock.authenticating) {
      unawaited(_lock.unlock());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _lock,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_lock.locked)
          Positioned.fill(
            child: Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: PopScope(
                canPop: false,
                child: SafeArea(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lock_rounded, size: 58),
                          const SizedBox(height: 18),
                          Text(
                            'Ourly is locked',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Use your fingerprint, face, or device screen lock to continue.',
                            textAlign: TextAlign.center,
                          ),
                          if (_lock.error != null) ...[
                            const SizedBox(height: 14),
                            Text(
                              _lock.error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _lock.authenticating
                                ? null
                                : _requestUnlock,
                            icon: const Icon(Icons.fingerprint_rounded),
                            label: Text(
                              _lock.authenticating ? 'Unlocking...' : 'Unlock',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
