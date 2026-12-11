package com.example.our_app

import android.app.Activity
import android.app.DownloadManager
import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.media.MediaScannerConnection
import androidx.core.content.FileProvider
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private var pendingSave: MethodChannel.Result? = null
    private var pendingFile: File? = null
    private var pendingInstall: MethodChannel.Result? = null
    private var pendingGallerySave: MethodChannel.Result? = null
    private var pendingGalleryBytes: ByteArray? = null
    private var pendingGalleryName: String? = null
    private var pendingGalleryMime: String? = null
    private val saveRequest = 8742
    private val installRequest = 8743
    private val galleryRequest = 8744

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        pendingSharedText = sharedText(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ourly/share")
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedText") {
                val value = pendingSharedText
                pendingSharedText = null
                result.success(value)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ourly/home_geofence")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "configure" -> try {
                        val coupleId = call.argument<String>("coupleId") ?: error("Missing coupleId")
                        val uid = call.argument<String>("uid") ?: error("Missing uid")
                        val latitude = call.argument<Double>("latitude") ?: error("Missing latitude")
                        val longitude = call.argument<Double>("longitude") ?: error("Missing longitude")
                        val radius = (call.argument<Number>("radiusMeters") ?: 200).toFloat()
                        OurlyHomeGeofence.configure(
                            this, coupleId, uid, latitude, longitude, radius,
                        ) { error -> runOnUiThread {
                            if (error == null) result.success(null)
                            else result.error("geofence_unavailable", error.message, null)
                        } }
                    } catch (error: Exception) {
                        result.error("geofence_invalid", error.message, null)
                    }
                    "disable" -> OurlyHomeGeofence.disable(this) { error -> runOnUiThread {
                        if (error == null) result.success(null)
                        else result.error("geofence_unavailable", error.message, null)
                    } }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ourly/gallery")
            .setMethodCallHandler { call, result ->
                if (call.method != "saveImage") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (pendingGallerySave != null) {
                    result.error("busy", "An image save is already in progress.", null)
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType")
                if (bytes == null || bytes.isEmpty() || bytes.size > 10 * 1024 * 1024 ||
                    fileName == null ||
                    mimeType == null ||
                    !Regex("Ourly_[A-Za-z0-9_-]+\\.(jpg|png|gif|webp)").matches(fileName) ||
                    mimeType !in setOf("image/jpeg", "image/png", "image/gif", "image/webp")) {
                    result.error("invalid_image", "The image data is invalid.", null)
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT < 29 &&
                    ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                    PackageManager.PERMISSION_GRANTED) {
                    pendingGallerySave = result
                    pendingGalleryBytes = bytes
                    pendingGalleryName = fileName
                    pendingGalleryMime = mimeType
                    requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), galleryRequest)
                    return@setMethodCallHandler
                }
                saveGalleryImage(bytes, fileName, mimeType, result)
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ourly/live_location")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> try {
                        val coupleId = call.argument<String>("coupleId") ?: error("Missing coupleId")
                        val uid = call.argument<String>("uid") ?: error("Missing uid")
                        ContextCompat.startForegroundService(
                            this,
                            OurlyLiveLocationService.startIntent(this, coupleId, uid),
                        )
                        result.success(true) // Changed to true so Dart knows it succeeded
                    } catch (error: Exception) {
                        result.error("live_location_start_failed", error.message, null)
                    }
                    "stop" -> {
                        val coupleId = call.argument<String>("coupleId")
                        val uid = call.argument<String>("uid")
                        startService(OurlyLiveLocationService.stopIntent(this, coupleId, uid))
                        result.success(true)
                    }
                    "isRunning" -> result.success(OurlyLiveLocationService.isEnabled(this))
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ourly/apk_updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "androidSdk" -> result.success(Build.VERSION.SDK_INT)
                    "inspectApk" -> Thread {
                        try {
                            inspectArchive(updateFile(call.argument<String>("path")),
                                call.argument<Number>("build")?.toLong() ?: -1)
                            runOnUiThread { result.success(null) }
                        } catch (error: Exception) {
                            runOnUiThread { result.error("invalid_apk", error.message, null) }
                        }
                    }.start()
                    "installApk" -> {
                        if (pendingInstall != null) result.error("busy", "An installation is already open.", null)
                        else try {
                            val file = updateFile(call.argument<String>("path"))
                            if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                                startActivity(Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ))
                                result.error(
                                    "unknown_sources_required",
                                    "Allow Ourly to install apps in Android settings, return here, and tap Update Now again.",
                                    null,
                                )
                            } else {
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.updates",
                                    file,
                                )
                                val intent = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    putExtra(Intent.EXTRA_RETURN_RESULT, true)
                                }
                                pendingInstall = result
                                startActivityForResult(intent, installRequest)
                            }
                        } catch (error: Exception) {
                            pendingInstall = null
                            result.error(
                                "install_unavailable",
                                error.message ?: "Android could not start the package installer.",
                                null,
                            )
                        }
                    }
                    "saveApk" -> {
                        if (pendingSave != null) result.error("busy", "A save is already open.", null)
                        else try {
                            pendingFile = updateFile(call.argument<String>("path"))
                            pendingSave = result
                            val name = call.argument<String>("name") ?: "Ourly-update.apk"
                            require(Regex("Ourly-[A-Za-z0-9.+_-]+\\.apk").matches(name))
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/vnd.android.package-archive"
                                putExtra(Intent.EXTRA_TITLE, name)
                                if (Build.VERSION.SDK_INT >= 26) putExtra(
                                    "android.provider.extra.INITIAL_URI",
                                    android.net.Uri.parse("content://com.android.externalstorage.documents/document/primary%3ADownload"))
                            }
                            startActivityForResult(intent, saveRequest)
                        } catch (error: Exception) {
                            pendingSave = null; pendingFile = null
                            result.error("save_unavailable", "Android's Save picker is unavailable.", null)
                        }
                    }
                    "openDownloads" -> try {
                        startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("downloads_unavailable", "Open your Files app and choose Downloads.", null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedText(intent)?.let { shareChannel?.invokeMethod("sharedText", it) }
    }

    @Deprecated("Permission callback retained for Android compatibility")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != galleryRequest) return
        val result = pendingGallerySave ?: return
        val bytes = pendingGalleryBytes
        val name = pendingGalleryName
        val mime = pendingGalleryMime
        pendingGallerySave = null
        pendingGalleryBytes = null
        pendingGalleryName = null
        pendingGalleryMime = null
        if (grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED ||
            bytes == null || name == null || mime == null) {
            result.error("permission_denied", "Storage permission is required on this Android version.", null)
            return
        }
        saveGalleryImage(bytes, name, mime, result)
    }

    private fun saveGalleryImage(
        bytes: ByteArray,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            var inserted: Uri? = null
            try {
                if (Build.VERSION.SDK_INT >= 29) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                        put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                        put(
                            MediaStore.Images.Media.RELATIVE_PATH,
                            "${Environment.DIRECTORY_PICTURES}/Ourly",
                        )
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val imageUri = contentResolver.insert(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        values,
                    ) ?: error("Unable to create a gallery image.")
                    inserted = imageUri
                    contentResolver.openOutputStream(imageUri, "w").use { output ->
                        requireNotNull(output) { "Unable to write the gallery image." }
                        output.write(bytes)
                    }
                    contentResolver.update(
                        imageUri,
                        ContentValues().apply {
                            put(MediaStore.Images.Media.IS_PENDING, 0)
                        },
                        null,
                        null,
                    )
                } else {
                    val directory = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                        "Ourly",
                    )
                    if (!directory.exists() && !directory.mkdirs()) {
                        error("Unable to create the Ourly gallery folder.")
                    }
                    val file = File(directory, fileName)
                    FileOutputStream(file).use { it.write(bytes) }
                    MediaScannerConnection.scanFile(
                        this,
                        arrayOf(file.absolutePath),
                        arrayOf(mimeType),
                        null,
                    )
                }
                runOnUiThread { result.success(true) }
            } catch (error: Exception) {
                inserted?.let { contentResolver.delete(it, null, null) }
                runOnUiThread {
                    result.error(
                        "save_failed",
                        error.message ?: "Unable to save the image. Check available storage.",
                        null,
                    )
                }
            }
        }.start()
    }

    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
    }

    private fun updateFile(path: String?): File {
        require(path != null) { "Missing APK." }
        val file = File(path).canonicalFile
        val root = File(cacheDir, "ourly_updates").canonicalFile
        require(file.parentFile == root && file.isFile && file.extension == "apk") { "Invalid APK location." }
        return file
    }

    @Suppress("DEPRECATION")
    private fun signatures(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= 28)
            info.signingInfo?.apkContentsSigners else info.signatures
        return signatures?.map { signature ->
            MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
                .joinToString("") { "%02x".format(it.toInt() and 255) }
        }?.toSet() ?: emptySet()
    }

    @Suppress("DEPRECATION")
    private fun inspectArchive(file: File, expectedBuild: Long) {
        val flags = if (Build.VERSION.SDK_INT >= 28)
            PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val archive = packageManager.getPackageArchiveInfo(file.path, flags)
            ?: throw IllegalArgumentException("This file is not an Android APK.")
        val installed = packageManager.getPackageInfo(packageName, flags)
        val archiveBuild = if (Build.VERSION.SDK_INT >= 28) archive.longVersionCode else archive.versionCode.toLong()
        val installedBuild = if (Build.VERSION.SDK_INT >= 28) installed.longVersionCode else installed.versionCode.toLong()
        require(archive.packageName == packageName && archiveBuild == expectedBuild && archiveBuild > installedBuild) {
            "This APK does not match the advertised Ourly upgrade."
        }
        if (Build.VERSION.SDK_INT >= 24) require((archive.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE) <= Build.VERSION.SDK_INT) {
            "This release does not support your Android version."
        }
        val expected = signatures(installed)
        require(expected.isNotEmpty() && signatures(archive) == expected) {
            "The APK signing certificate differs from your installed Ourly app."
        }
    }

    @Deprecated("Android callback retained for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == installRequest) {
            val result = pendingInstall ?: return
            pendingInstall = null
            result.success(resultCode == Activity.RESULT_OK)
            return
        }
        if (requestCode != saveRequest) return
        val result = pendingSave ?: return
        val file = pendingFile
        val destination = data?.data
        pendingSave = null; pendingFile = null
        if (resultCode != Activity.RESULT_OK || destination == null || file == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                contentResolver.openOutputStream(destination, "w").use { output ->
                    requireNotNull(output) { "Unable to open the selected destination." }
                    file.inputStream().use { input -> input.copyTo(output) }
                }
                runOnUiThread { result.success(true) }
            } catch (error: Exception) {
                try { android.provider.DocumentsContract.deleteDocument(contentResolver, destination) }
                catch (_: Exception) { }
                runOnUiThread { result.error("save_failed", "Unable to save the APK. Check available storage.", null) }
            }
        }.start()
    }
}
