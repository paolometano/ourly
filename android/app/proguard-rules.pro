# shared_preferences_android 2.5.x calls these APIs through generated JNI
# strings. Preserve both the methods and the types in their JVM signatures.
# Without this, R8 renames Continuation and getAll cannot be found at startup.
-keep,includedescriptorclasses class io.flutter.plugins.sharedpreferences.** { *; }
-keep interface kotlin.coroutines.Continuation { *; }
-keep class kotlin.Unit { *; }
-keep class kotlin.jvm.internal.DefaultConstructorMarker { *; }

# jni 1.1.0 also loads these coroutine runtime classes by literal JVM names
# from Dart (lib/src/kotlin.dart). R8 cannot see those lookups. Retain the
# classes, fields, and methods used to invoke suspend APIs and unwrap results.
-keep,includedescriptorclasses class kotlin.coroutines.intrinsics.** { *; }
-keep,includedescriptorclasses class kotlin.Result { *; }
-keep,includedescriptorclasses class kotlin.Result$Failure { *; }
