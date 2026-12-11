package com.example.our_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.google.android.gms.location.GeofencingEvent

class OurlyHomeGeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        val event = GeofencingEvent.fromIntent(intent)
        if (event == null || event.hasError()) {
            pending.finish()
            return
        }
        OurlyHomeGeofence.handleTransition(context, event.geofenceTransition) {
            pending.finish()
        }
    }
}
