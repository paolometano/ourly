# Android launch icon freeze

The October 20, 2026 cold launch on the connected Infinix reproduced an
uncaught `NoSuchMethodError` for `SharedPreferencesApiRegistrar.getAll`.
Firebase's native initialization succeeded. The exception occurred while
loading preferences in `main`, before the first Flutter screen was drawn.

The failing release mapping renamed `kotlin.coroutines.Continuation` to `st`
and `kotlin.Unit` to `p53`. The installed `shared_preferences_android` 2.5.1
JNI bindings look up those types using their original names and signatures.
Debug builds do not exercise this R8 optimization failure.

## Changes

- Release builds load `android/app/proguard-rules.pro`, which preserves the
  shared-preferences bridge and Kotlin types referenced by its JNI strings.
  Optimization remains enabled for the rest of the application.
- `main` draws `OurlyStartup` immediately. Required initialization has a
  25-second timeout and a centered retry action. Retry reuses any operation
  still pending after a timeout.
- Notifications start after the app opens. A slow or failed notification
  service cannot prevent login or the app screens from appearing.
- Version is `1.0.1+2` for an in-place update. App ID and signing configuration
  are preserved; no uninstall or app-data clearing is required.

Regression tests cover first-frame loading, plugin errors with successful
retry, pending initialization timeouts, and notification failures. Verify
the optimized APK with `flutter build apk --release` and a cold device launch;
analyze/widget tests or a debug build alone cannot verify JNI/R8 behavior.

Android's [JNI keep-rule guidance](https://developer.android.com/topic/performance/app-optimization/keep-rule-examples#jni)
explains why native method lookups and descriptor types must be preserved.

## October 21 follow-up: coroutine runtime JNI lookups

The connected phone's 1.0.2+3 release logs showed a
`ClassNotFoundException` for
`kotlin/coroutines/intrinsics/CoroutineSingletons`. The previous keep rules
covered method signature types but missed the classes loaded directly by
`jni` 1.1.0's `lib/src/kotlin.dart`: coroutine intrinsics, `kotlin.Result`, and
`kotlin.Result$Failure`. The map confirmed they were renamed (`eu`, `db2`,
and `cb2`).

Version 1.0.3+4 adds keep rules for those classes and all their members, including
the result `value`/`exception` fields and `getCOROUTINE_SUSPENDED` runtime method.
Run `node tools/check_android_jni.mjs` after the optimized release build to
check every packaged class loaded by name in the installed JNI/preferences
bindings. It fails on the affected release map, reproducing the phone's error
without needing to repeatedly discover missing classes at startup.

With AGP 9, the current plaintext map is under
`build/app/intermediates/mapping/release/minifyReleaseWithR8/mapping.txt`.
The older `outputs/mapping/release/mapping.txt` can remain stale while the
actual new output is `mapping.prt`; the checker selects the newest plaintext map.
