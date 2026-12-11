package com.example.our_app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.*
import com.google.firebase.FirebaseApp
import com.google.firebase.Timestamp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.SetOptions
import com.google.android.gms.tasks.CancellationTokenSource
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import java.util.Date

class OurlyLiveLocationService : Service() {
    private lateinit var fused: FusedLocationProviderClient
    private var callback: LocationCallback? = null

    private var coupleId: String? = null
    private var uid: String? = null
    private var lastPublished: Location? = null
    private var lastPublishedAt = 0L

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val publishMutex = Mutex()
    private var stationaryJob: Job? = null
    private var coupleListener: ListenerRegistration? = null

    override fun onCreate() {
        super.onCreate()
        if (FirebaseApp.getApps(this).isEmpty()) FirebaseApp.initializeApp(this)
        fused = LocationServices.getFusedLocationProviderClient(this)
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == actionStop) {
            disable(intent.getStringExtra(coupleKey) ?: stored(coupleKey), intent.getStringExtra(uidKey) ?: stored(uidKey))
            return START_NOT_STICKY
        }

        coupleId = intent?.getStringExtra(coupleKey) ?: stored(coupleKey)
        uid = intent?.getStringExtra(uidKey) ?: stored(uidKey)

        if (coupleId.isNullOrBlank() || uid.isNullOrBlank()) {
            stopSelf()
            return START_NOT_STICKY
        }

        preferences().edit().putBoolean(enabledKey, true)
            .putString(coupleKey, coupleId).putString(uidKey, uid).apply()

        startForeground(notificationId, notification())
        validateAndTrack()
        return START_STICKY // Ensures service restarts if Android kills it for memory
    }

    private fun validateAndTrack() {
        val cid = coupleId ?: return disable(null, null)
        val userId = uid ?: return disable(cid, null)
        val currentAuth = FirebaseAuth.getInstance().currentUser

        if (currentAuth?.uid != userId || !hasPermissions()) return disable(cid, userId)

        // Listen continuously to the couple document. Stops tracking instantly if user is removed.
        coupleListener?.remove()
        coupleListener = FirebaseFirestore.getInstance().collection("couples").document(cid)
            .addSnapshotListener { snapshot, error ->
                if (error != null || snapshot == null || !snapshot.exists()) {
                    return@addSnapshotListener disable(cid, userId)
                }
                val members = snapshot.get("memberIds") as? List<*>
                if (members?.contains(userId) != true) {
                    disable(cid, userId)
                } else if (callback == null) {
                    requestUpdates()
                }
            }
    }

    private fun requestUpdates() {
        if (!hasPermissions() || callback != null) return

        // Removed setMinUpdateDistanceMeters to ensure time-based triggers continue
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 30_000L)
            .setMinUpdateIntervalMillis(20_000L)
            .setMaxUpdateDelayMillis(60_000L)
            .build()

        callback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                result.lastLocation?.let { loc ->
                    serviceScope.launch { publishIfNeeded(loc) }
                }
            }
        }

        try {
            fused.requestLocationUpdates(request, callback!!, mainLooper)
        } catch (_: SecurityException) {
            disable(coupleId, uid)
        }
    }

    private suspend fun publishIfNeeded(location: Location) {
        publishMutex.withLock {
            if (!hasPermissions()) return disable(coupleId, uid)
            val cid = coupleId ?: return disable(null, uid)
            val userId = uid ?: return disable(cid, null)
            if (FirebaseAuth.getInstance().currentUser?.uid != userId) return disable(cid, userId)

            val now = System.currentTimeMillis()
            if (location.time < now - 5 * 60_000L || location.time > now + 30_000L) return
            val moved = lastPublished?.distanceTo(location) ?: Float.MAX_VALUE
            if (moved < 25f && now - lastPublishedAt < 5 * 60_000L) return

            val data = mapOf(
                "latitude" to location.latitude,
                "longitude" to location.longitude,
                "accuracyMeters" to location.accuracy.toDouble(),
                "capturedAt" to Timestamp(Date(location.time)),
                "updatedAt" to FieldValue.serverTimestamp(),
                "sharingEnabled" to true
            )

            try {
                writeWithBackoff(cid, userId, data)
                lastPublished = location
                lastPublishedAt = now
                resetStationaryTimer()
            } catch (e: Exception) {
                if ((e as? FirebaseFirestoreException)?.code == FirebaseFirestoreException.Code.PERMISSION_DENIED) {
                    disable(cid, userId)
                }
            }
        }
    }

    // Bounded exponential backoff for network/temporary Firestore failures
    private suspend fun writeWithBackoff(cid: String, userId: String, data: Map<String, Any>) {
        var delayMs = 1000L
        val maxDelay = 16000L
        val docRef = FirebaseFirestore.getInstance().collection("couples").document(cid)
            .collection("liveLocations").document(userId)

        while (true) {
            try {
                docRef.set(data, SetOptions.merge()).await()
                return
            } catch (e: Exception) {
                if (e is FirebaseFirestoreException && e.code == FirebaseFirestoreException.Code.PERMISSION_DENIED) throw e
                if (delayMs > maxDelay) throw e
                delay(delayMs)
                delayMs *= 2
            }
        }
    }

    private fun resetStationaryTimer() {
        stationaryJob?.cancel()
        stationaryJob = serviceScope.launch {
            delay(5 * 60_000L)
            if (!hasPermissions()) return@launch disable(coupleId, uid)
            try {
                val location = fused.getCurrentLocation(
                    Priority.PRIORITY_BALANCED_POWER_ACCURACY,
                    CancellationTokenSource().token,
                ).await()
                if (location != null) publishIfNeeded(location)
            } catch (error: Exception) {
                if ((error as? FirebaseFirestoreException)?.code ==
                    FirebaseFirestoreException.Code.PERMISSION_DENIED
                ) {
                    disable(coupleId, uid)
                }
            }
        }
    }

    private fun disable(cid: String?, userId: String?) {
        preferences().edit().clear().apply()
        coupleListener?.remove()
        stationaryJob?.cancel()

        // Stop GPS hardware immediately, regardless of network state
        callback?.let { fused.removeLocationUpdates(it) }
        callback = null
        stopForeground(STOP_FOREGROUND_REMOVE)

        // Fire-and-forget the disable flag so the service can die without waiting for offline sync
        if (!cid.isNullOrBlank() && !userId.isNullOrBlank() && FirebaseAuth.getInstance().currentUser?.uid == userId) {
            CoroutineScope(Dispatchers.IO).launch {
                try {
                    FirebaseFirestore.getInstance().collection("couples").document(cid)
                        .collection("liveLocations").document(userId).set(
                            mapOf("sharingEnabled" to false, "updatedAt" to FieldValue.serverTimestamp()),
                            SetOptions.merge()
                        ).await()
                } catch (_: Exception) {}
            }
        }
        stopSelf()
    }

    private fun hasPermissions(): Boolean {
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val background = Build.VERSION.SDK_INT < 29 || ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED
        return fine && background
    }

    private fun notification() = NotificationCompat.Builder(this, channelId)
        .setSmallIcon(android.R.drawable.ic_menu_mylocation)
        .setContentTitle("Ourly Live Location")
        .setContentText("Sharing location with your partner")
        .setOngoing(true)
        .setCategory(NotificationCompat.CATEGORY_SERVICE)
        .setContentIntent(PendingIntent.getActivity(this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        .build()

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(channelId, "Live Location Sharing", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun preferences() = getSharedPreferences(prefsName, Context.MODE_PRIVATE)
    private fun stored(key: String) = preferences().getString(key, null)
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val actionStart = "com.example.our_app.LIVE_LOCATION_START"
        private const val actionStop = "com.example.our_app.LIVE_LOCATION_STOP"
        private const val prefsName = "ourly_live_location"
        private const val enabledKey = "enabled"
        private const val coupleKey = "coupleId"
        private const val uidKey = "uid"
        private const val channelId = "ourly_live_location"
        private const val notificationId = 19042

        fun startIntent(context: Context, coupleId: String, uid: String) =
            Intent(context, OurlyLiveLocationService::class.java).apply {
                action = actionStart
                putExtra(coupleKey, coupleId)
                putExtra(uidKey, uid)
            }

        fun stopIntent(context: Context, coupleId: String?, uid: String?) =
            Intent(context, OurlyLiveLocationService::class.java).apply {
                action = actionStop
                coupleId?.let { putExtra(coupleKey, it) }
                uid?.let { putExtra(uidKey, it) }
            }

        fun isEnabled(context: Context): Boolean =
            context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
                .getBoolean(enabledKey, false)
    }
}
