# Mapbox release builds

Ourly initializes Mapbox in Dart before any map widget is created. The Android
Mapbox SDK does not require a second manifest token when
`MapboxOptions.setAccessToken` is used.

Keep the public access token outside source control and build from PowerShell:

```powershell
$env:MAPBOX_ACCESS_TOKEN = '<public Mapbox token>'
flutter build apk --release --dart-define=MAPBOX_ACCESS_TOKEN=$env:MAPBOX_ACCESS_TOKEN
```

The Android release build fails during Gradle configuration when the Dart
define is absent, preventing an unusable APK from being created.
