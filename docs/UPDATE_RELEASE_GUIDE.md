# Publishing Ourly Android updates

Ourly reads a small public HTTPS manifest and keeps APKs in Google Drive. The
manifest is hosted on the project's existing Firebase Hosting site; users do
not need a Google account or access to a private Drive folder.

## 1. Increase the app version

In `pubspec.yaml`, set a user-facing version and a build number greater than
every build already distributed:

```yaml
version: 1.0.5+6
```

The value before `+` is the version name; the number after `+` becomes
Android's `versionCode`. Never reuse or lower a published build number.

## 2. Build the signed APK

Keep the existing application ID and signing key. Configure the existing
`android/key.properties` with the release keystore before publishing; a build
that reports the debug-signing fallback is for local testing only.

```powershell
flutter pub get
flutter build apk --release
```

The output is `build\app\outputs\flutter-apk\app-release.apk`. Test that file
on an Android device before publishing it.

## 3. Name and upload the APK

Copy the built APK to a versioned filename, for example
`Ourly-1.0.5+6.apk`. Upload the file (not a folder link) to the existing Ourly
Google Drive release folder. Set the individual APK file to **Anyone with the
link — Viewer** so the app can download it without Google credentials.

## 4. Create the individual APK sharing link

In Drive, open the uploaded APK's sharing dialog and copy its link. It should
refer to that file, for example `https://drive.google.com/file/d/FILE_ID/view`.
Do not use the release-folder URL. The app extracts the file ID and requests
the public download endpoint; it never scrapes Drive folder pages. Drive quota,
permission, or confirmation pages are reported and offered as a browser
fallback rather than treated as an APK.

## 5. Calculate the SHA-256 checksum

In PowerShell, calculate the hash of the exact APK that was uploaded:

```powershell
Get-FileHash -LiteralPath .\Ourly-1.0.5+6.apk -Algorithm SHA256
```

Copy the 64-character `Hash` value. Do not estimate or reuse a hash from a
different build.

## 6. Update the release manifest

Edit `updates\release.json` with values from the APK you just built and
uploaded. The updater's accepted fields are:

```json
{
  "latest_version": "VERSION_NAME",
  "latest_build": BUILD_NUMBER,
  "minimum_supported_build": 0,
  "required": false,
  "application_id": "com.example.our_app",
  "min_android_sdk": 23,
  "apk_url": "INDIVIDUAL_PUBLIC_DRIVE_APK_LINK",
  "sha256": "64_CHARACTER_SHA256",
  "release_notes": "Short description of this release"
}
```

Replace every example value with verified release data. `latest_build` must
match the APK's Android version code and be greater than the build installed on
devices that should update. `application_id` must remain
`com.example.our_app` unless the app's registered ID is intentionally changed.
The installed app checks the package ID, version code, signing certificate,
APK structure, and SHA-256 before starting Android's installer.

For an optional release, keep `required` false and
`minimum_supported_build` at `0`. To require a release, set `required` true and
set `minimum_supported_build` to a positive build number no greater than
`latest_build`. Only installations below that minimum are required to update.
Do not set a minimum floor until the APK has been tested and is publicly
available.

## 7. Publish the manifest

This project already configures the Firebase Hosting site and cache headers in
`firebase.updates.json`; the app's default endpoint is
`https://ourly-fefb7.web.app/release.json`. From the project root, publish only
that Hosting configuration:

```powershell
firebase.cmd deploy --only hosting --config firebase.updates.json --project ourly-fefb7
```

This command does not deploy Firestore rules or Cloud Functions. Check the
published JSON over HTTPS before asking users to update:

```powershell
Invoke-RestMethod https://ourly-fefb7.web.app/release.json
```

Vercel is not required. If you choose it instead, publish the `updates`
directory as a static site with `release.json` available at the site's
`/release.json` path, then build Ourly with
`--dart-define=OURLY_RELEASE_MANIFEST_URL=https://YOUR-VERCEL-HOST/release.json`.
Use the real HTTPS deployment URL; no private Vercel or Drive credentials
belong in the app.

## 8. Test the update on Android

Use a test device with an older Ourly APK installed. Build and sign the new
APK with the same application ID and release key, publish its matching
manifest, and verify:

1. Startup or **Settings → Check for Updates** displays the installed and
   published versions, release notes, and update choices.
2. **Later** dismisses an optional release across app restarts; manual checking
   can still show it.
3. **Update Now** reports download progress, checks the checksum and APK
   identity, then opens Android's standard installation confirmation.
4. If Android requests permission for Ourly to install APKs, enable **Allow
   from this source** in Android settings and return to Ourly to retry.
5. Confirm the update without uninstalling Ourly. Check that the new version
   opens and existing sign-in, preferences, and shared data remain available.
6. Test offline mode, an invalid Drive link, a wrong checksum, and a canceled
   installation. None should install an unverified APK or block app startup.

The browser fallback is intentionally manual and is not verified by Ourly.
Proceed only when Android's package installer identifies a valid Ourly update
and accepts its signature.

## 9. Recover from a failed update

- If the manifest or download is wrong, restore the last known-good manifest
  and republish it. Users who have not installed the bad APK can retry later.
- If an APK is already installed, Android will not accept a lower version
  code. Build a corrected APK with a still higher version code and the same
  signing key, then publish its new URL and checksum.
- Do not uninstall the existing app to recover; uninstalling can remove local
  app data. Existing data is preserved by an in-place signed upgrade.
- If Android rejects the signing certificate or package ID, stop distribution
  and rebuild with the original release key and application ID.
- If Drive serves an HTML confirmation, permission, or quota page, check that
  the individual APK is publicly viewable and that its direct sharing link is
  in the manifest. The browser fallback is available for manual recovery, but
  does not bypass Android's signature verification or confirmation.
