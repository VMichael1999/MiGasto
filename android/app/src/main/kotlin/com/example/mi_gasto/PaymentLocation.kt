package com.example.mi_gasto

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * «Guardar dónde pagaste» (Ajustes): al detectar un gasto se toma la ubicación de ese momento y
 * se le pasa a Flutter para el movimiento. La lectura corre con la app cerrada, así que hace
 * falta la ubicación «Permitir todo el tiempo». Nunca en los ingresos: llegan donde estés, no
 * donde se hizo el pago.
 */
object PaymentLocation {
    private const val TAG = "PaymentLocation"
    private const val PREFS = "FlutterSharedPreferences"
    private const val KEY_ENABLED = "flutter.migasto_save_payment_location"

    /** Un pago leído más tarde (al reconectarse el lector) ya no está donde estás ahora. */
    const val MAX_PAYMENT_AGE_MS = 2 * 60 * 1000L

    /** La última ubicación conocida sirve si es de hace poco y bastante precisa. */
    const val MAX_FIX_AGE_MS = 2 * 60 * 1000L
    const val MAX_FIX_ACCURACY_M = 100f

    fun enabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, false)

    /** Ubicación permitida «todo el tiempo» (antes de Android 10 no existe la diferencia). */
    fun hasBackgroundPermission(context: Context): Boolean {
        fun granted(p: String) = ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED
        val foreground = granted(Manifest.permission.ACCESS_FINE_LOCATION) ||
            granted(Manifest.permission.ACCESS_COARSE_LOCATION)
        val background = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        return foreground && background
    }

    /** Si este pago lleva ubicación: un gasto recién hecho, con el ajuste y el permiso. */
    fun shouldCapture(type: String, enabled: Boolean, permitted: Boolean, at: Long, now: Long): Boolean =
        type == "gasto" && enabled && permitted && now - at in 0..MAX_PAYMENT_AGE_MS

    /** Si una ubicación ya conocida (de [fixAt], con [accuracy] metros) sirve para un pago de [now]. */
    fun isUsableFix(fixAt: Long, accuracy: Float?, now: Long): Boolean =
        now - fixAt in 0..MAX_FIX_AGE_MS && accuracy != null && accuracy <= MAX_FIX_ACCURACY_M

    /**
     * Toma la ubicación del gasto [ref] y la deja en la cola para Flutter. No bloquea: si hace
     * falta pedir una ubicación nueva, llega en unos segundos.
     */
    fun capture(context: Context, ref: String, type: String, at: Long) {
        val app = context.applicationContext
        val now = System.currentTimeMillis()
        if (!shouldCapture(type, enabled(app), hasBackgroundPermission(app), at, now)) return
        val manager = app.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
        try {
            if (!manager.isLocationEnabled()) {
                Log.d(TAG, "ubicación del teléfono apagada")
                return
            }
            val recent = lastKnown(manager)
            if (recent != null && isUsableFix(recent.time, if (recent.hasAccuracy()) recent.accuracy else null, now)) {
                deliver(app, ref, recent)
                return
            }
            requestCurrent(app, manager) { location -> if (location != null) deliver(app, ref, location) }
        } catch (e: SecurityException) {
            Log.w(TAG, "sin permiso de ubicación", e)
        }
    }

    private fun LocationManager.isLocationEnabled(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLocationEnabled
        else isProviderEnabled(LocationManager.GPS_PROVIDER) || isProviderEnabled(LocationManager.NETWORK_PROVIDER)

    @Suppress("MissingPermission")
    private fun lastKnown(manager: LocationManager): Location? =
        manager.getProviders(true)
            .mapNotNull { runCatching { manager.getLastKnownLocation(it) }.getOrNull() }
            .maxByOrNull { it.time }

    /** El proveedor más preciso disponible: el combinado de Google, el GPS o la red. */
    private fun bestProvider(manager: LocationManager): String? {
        val enabled = manager.getProviders(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && LocationManager.FUSED_PROVIDER in enabled) {
            return LocationManager.FUSED_PROVIDER
        }
        return listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).firstOrNull { it in enabled }
    }

    @Suppress("MissingPermission", "DEPRECATION")
    private fun requestCurrent(context: Context, manager: LocationManager, onResult: (Location?) -> Unit) {
        val provider = bestProvider(manager) ?: return onResult(null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            manager.getCurrentLocation(provider, CancellationSignal(), ContextCompat.getMainExecutor(context)) {
                onResult(it)
            }
        } else {
            manager.requestSingleUpdate(provider, { onResult(it) }, Looper.getMainLooper())
        }
    }

    private fun deliver(context: Context, ref: String, location: Location) {
        Log.d(TAG, "ubicación del gasto lista (±${location.accuracy.toInt()} m)")
        NativeQueue.enqueueLocation(
            context, ref, location.latitude, location.longitude,
            if (location.hasAccuracy()) location.accuracy.toDouble() else null,
        )
        Handler(Looper.getMainLooper()).post { MyAccessibilityService.notifyFlutterSaved() }
    }
}
