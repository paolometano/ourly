package com.example.our_app

import android.Manifest
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices

object OurlyHomeGeofence {
    private const val prefsName = "ourly_home_geofence"
    private const val enabledKey = "enabled"
    private const val coupleKey = "coupleId"
    private const val uidKey = "uid"
    private const val latitudeKey = "latitude"
    private const val longitudeKey = "longitude"
    private const val radiusKey = "radiusMeters"
    private const val armedKey = "armed"
    private const val geofenceId = "ourly_home"

    fun configure(
        context: Context,
        coupleId: String,
        uid: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Float,
        onComplete: (Exception?) -> Unit,
    ) {
        if (!hasLocationPermission(context)) {
            onComplete(SecurityException("Background location permission is required."))
            return
        }
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val pendingIntent = pendingIntent(context)
        LocationServices.getGeofencingClient(context).removeGeofences(pendingIntent)
            .addOnCompleteListener {
                val geofence = Geofence.Builder()
                    .setRequestId(geofenceId)
                    .setCircularRegion(latitude, longitude, radiusMeters)
                    .setExpirationDuration(Geofence.NEVER_EXPIRE)
                    .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_EXIT or Geofence.GEOFENCE_TRANSITION_ENTER)
                    .build()
                val request = GeofencingRequest.Builder()
                    .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
                    .addGeofence(geofence)
                    .build()
                LocationServices.getGeofencingClient(context)
                    .addGeofences(request, pendingIntent)
                    .addOnSuccessListener {
                        prefs.edit()
                            .putBoolean(enabledKey, true)
                            .putString(coupleKey, coupleId)
                            .putString(uidKey, uid)
                            .putFloat(latitudeKey, latitude.toFloat())
                            .putFloat(longitudeKey, longitude.toFloat())
                            .putFloat(radiusKey, radiusMeters)
                            .putBoolean(armedKey, true)
                            .apply()
                        onComplete(null)
                    }
                    .addOnFailureListener { error -> onComplete(error) }
            }
    }

    fun disable(context: Context, onComplete: (Exception?) -> Unit) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        LocationServices.getGeofencingClient(context).removeGeofences(pendingIntent(context))
            .addOnCompleteListener {
                prefs.edit().clear().apply()
                onComplete(null)
            }
    }

    fun restore(context: Context) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(enabledKey, false)) return
        val coupleId = prefs.getString(coupleKey, null) ?: return
        val uid = prefs.getString(uidKey, null) ?: return
        configure(
            context,
            coupleId,
            uid,
            prefs.getFloat(latitudeKey, 0f).toDouble(),
            prefs.getFloat(longitudeKey, 0f).toDouble(),
            prefs.getFloat(radiusKey, 200f),
        ) { }
    }

    fun handleTransition(context: Context, transition: Int, onComplete: () -> Unit) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(enabledKey, false)) {
            onComplete()
            return
        }
        if (transition == Geofence.GEOFENCE_TRANSITION_ENTER) {
            prefs.edit().putBoolean(armedKey, true).apply()
            onComplete()
            return
        }
        if (transition != Geofence.GEOFENCE_TRANSITION_EXIT ||
            !prefs.getBoolean(armedKey, true)) {
            onComplete()
            return
        }
        val coupleId = prefs.getString(coupleKey, null) ?: run { onComplete(); return }
        val uid = prefs.getString(uidKey, null) ?: run { onComplete(); return }
        val eventId = "${uid}_${System.currentTimeMillis()}"
        prefs.edit().putBoolean(armedKey, false).apply()
        com.google.firebase.firestore.FirebaseFirestore.getInstance()
            .collection("couples").document(coupleId)
            .collection("homeDepartures").document(eventId)
            .set(mapOf(
                "uid" to uid,
                "eventId" to eventId,
                "transition" to "exit",
                "createdAt" to com.google.firebase.firestore.FieldValue.serverTimestamp(),
            ))
            .addOnCompleteListener { task ->
                if (!task.isSuccessful) {
                    // Re-arm only when the event was not accepted by Firestore.
                    prefs.edit().putBoolean(armedKey, true).apply()
                }
                onComplete()
            }
    }

    private fun hasLocationPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun pendingIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        19041,
        Intent(context, OurlyHomeGeofenceReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )
}
