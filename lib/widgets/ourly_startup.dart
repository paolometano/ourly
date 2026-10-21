import 'dart:async';

import 'package:flutter/material.dart';

/// Draws a first frame before plugins initialize, with a recoverable error UI.
class OurlyStartup extends StatefulWidget {
  const OurlyStartup({
    super.key,
    required this.initialize,
    required this.child,
    this.afterStartup,
    this.timeout = const Duration(seconds: 25),
  });

  final Future<void> Function() initialize;
  final Future<void> Function()? afterStartup;
  final Duration timeout;
  final Widget child;

  @override
  State<OurlyStartup> createState() => _OurlyStartupState();
}

class _OurlyStartupState extends State<OurlyStartup> {
  Future<void>? _initialization;
  bool _ready = false;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Ensure even synchronous plugin work starts after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // A timed-out native operation may still complete. Retry waits on that
      // same operation instead of starting a second Firebase initialization.
      _initialization ??= Future<void>.sync(widget.initialize).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          _initialization = null;
          Error.throwWithStackTrace(error, stack);
        },
      );
      await _initialization!.timeout(widget.timeout);
      if (!mounted) return;
      setState(() => _ready = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_startOptionalServices());
      });
    } catch (error, stack) {
      debugPrint('Ourly startup failed: $error\n$stack');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is TimeoutException
            ? 'Startup is taking longer than expected. Please try again.'
            : 'Unable to start Ourly. Please try again.';
      });
    }
  }

  Future<void> _startOptionalServices() async {
    try {
      await widget.afterStartup?.call().timeout(const Duration(seconds: 10));
    } catch (error, stack) {
      // Notifications must never stop login or the rest of the app opening.
      debugPrint('Ourly optional startup service: $error\n$stack');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;
    const pink = Color(0xFFF0558A);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: pink),
        scaffoldBackgroundColor: const Color(0xFFFFF5F8),
      ),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.favorite_rounded, color: pink, size: 72),
                  const Text(
                    'Ourly',
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 24),
                  if (_busy) ...[
                    const CircularProgressIndicator(color: pink),
                    const SizedBox(height: 16),
                    const Text('Opening our space...'),
                  ] else ...[
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _start,
                      child: const Text('Try again'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
