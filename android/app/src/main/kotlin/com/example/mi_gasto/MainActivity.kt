package com.example.mi_gasto

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.provider.Settings
import android.net.Uri

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.example.mi_gasto/accessibility"
    private val REQUEST_LOCATION = 1002
    private val REQUEST_BACKGROUND_LOCATION = 1003

    /** Captura compartida ya leída (`{"boxes": [...]}`), hasta que Flutter la pida. */
    private var pendingCapture: String? = null

    /**
     * «Guardar dónde pagaste»: primero la ubicación mientras se usa y después «Permitir todo el
     * tiempo» (desde Android 11 eso abre los ajustes de ubicación de la app). Si ya se pidió y se
     * negó, Android no vuelve a preguntar: se abren los ajustes de la app.
     */
    private fun requestBackgroundLocation() {
        fun granted(p: String) = androidx.core.content.ContextCompat.checkSelfPermission(this, p) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        val prefs = getSharedPreferences("migasto_native_state", MODE_PRIVATE)
        val foreground = granted(android.Manifest.permission.ACCESS_FINE_LOCATION)
        when {
            !foreground && !prefs.getBoolean("asked_location", false) -> {
                prefs.edit().putBoolean("asked_location", true).apply()
                androidx.core.app.ActivityCompat.requestPermissions(
                    this,
                    arrayOf(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION),
                    REQUEST_LOCATION,
                )
            }
            foreground && !PaymentLocation.hasBackgroundPermission(this) &&
                !prefs.getBoolean("asked_background_location", false) -> askBackgroundLocation()
            else -> DeviceTweaks.openAppDetails(this)
        }
    }

    private fun askBackgroundLocation() {
        getSharedPreferences("migasto_native_state", MODE_PRIVATE).edit()
            .putBoolean("asked_background_location", true).apply()
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            androidx.core.app.ActivityCompat.requestPermissions(
                this, arrayOf(android.Manifest.permission.ACCESS_BACKGROUND_LOCATION), REQUEST_BACKGROUND_LOCATION,
            )
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        // Concedida la ubicación mientras se usa, se sigue con «todo el tiempo».
        if (requestCode == REQUEST_LOCATION && grantResults.any { it == android.content.pm.PackageManager.PERMISSION_GRANTED } &&
            !PaymentLocation.hasBackgroundPermission(this)
        ) {
            askBackgroundLocation()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        MyAccessibilityService.registerChannel(channel)

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isAccessibilityServiceEnabled" -> {
                    result.success(isAccessibilityServiceEnabled())
                }
                "openAccessibilitySettings" -> {
                    val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                    startActivity(intent)
                    result.success(true)
                }
                "isNotificationListenerEnabled" -> {
                    val enabled = androidx.core.app.NotificationManagerCompat
                        .getEnabledListenerPackages(this)
                    result.success(enabled.contains(packageName))
                }
                "openNotificationListenerSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(true)
                }
                "isPostNotificationsGranted" -> result.success(PaymentNotifier.canNotify(this))
                "requestPostNotifications" -> {
                    // La primera vez se pide el permiso; si ya se pidió y sigue apagado, se abren los ajustes.
                    val prefs = getSharedPreferences("migasto_native_state", MODE_PRIVATE)
                    val needsRuntime = android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU &&
                        androidx.core.content.ContextCompat.checkSelfPermission(
                            this, android.Manifest.permission.POST_NOTIFICATIONS,
                        ) != android.content.pm.PackageManager.PERMISSION_GRANTED
                    if (needsRuntime && !prefs.getBoolean("asked_post_notifications", false)) {
                        prefs.edit().putBoolean("asked_post_notifications", true).apply()
                        androidx.core.app.ActivityCompat.requestPermissions(
                            this, arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1001,
                        )
                    } else {
                        startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
                        )
                    }
                    result.success(true)
                }
                "isBackgroundLocationGranted" -> result.success(PaymentLocation.hasBackgroundPermission(this))
                "requestBackgroundLocation" -> {
                    requestBackgroundLocation()
                    result.success(true)
                }
                "isBatteryUnrestricted" -> {
                    // Sin restricciones: el sistema no duerme la app en segundo plano.
                    val power = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                    result.success(power.isIgnoringBatteryOptimizations(packageName))
                }
                "openBatterySettings" -> {
                    // La ficha de la app: ahí está Batería > Sin restricciones.
                    startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
                    )
                    result.success(true)
                }
                "requestOverlayPermission" -> {
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "isOverlayPermissionGranted" -> {
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                        result.success(Settings.canDrawOverlays(this))
                    } else {
                        result.success(true)
                    }
                }
                "autostartVendor" -> result.success(DeviceTweaks.autostartVendor())
                "openAutostartSettings" -> result.success(DeviceTweaks.openAutostart(this))
                "mayNeedRestrictedSettings" -> result.success(DeviceTweaks.mayNeedRestrictedSettings(this))
                "openAppDetails" -> result.success(DeviceTweaks.openAppDetails(this))
                "takeSharedCapture" -> {
                    result.success(pendingCapture)
                    pendingCapture = null
                }
                "readCaptureLog" -> result.success(CaptureLog.of(this).read())
                "clearCaptureLog" -> {
                    CaptureLog.of(this).clear()
                    result.success(true)
                }
                "updateHomeWidgets" -> {
                    // Lo que muestran los widgets (`WidgetSnapshot` en Flutter).
                    val json = call.arguments as? String
                    if (json != null) HomeWidgets.save(this, json)
                    result.success(json != null)
                }
                "takeNativeQueue" -> {
                    // Pagos que el código nativo detectó mientras la app estaba cerrada.
                    result.success(NativeQueue.take(this))
                }
                "simulateNotification" -> {
                    val text = call.argument<String>("text") ?: ""
                    MyAccessibilityService.simulateNotification(text, this)
                    result.success(true)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
        
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        // Si el sistema soltó el lector de notificaciones (pasa con el ahorro de batería),
        // se le pide que vuelva a conectarse.
        val enabled = androidx.core.app.NotificationManagerCompat.getEnabledListenerPackages(this)
        if (enabled.contains(packageName)) {
            try {
                android.service.notification.NotificationListenerService.requestRebind(
                    android.content.ComponentName(this, PaymentNotificationListener::class.java),
                )
            } catch (e: Exception) {
                // Sin conexión posible por ahora: no es esencial.
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent) {
        // «Compartir» una captura a MiGasto desde Yape, el banco o la galería.
        if (intent.action == Intent.ACTION_SEND && intent.type?.startsWith("image/") == true) {
            @Suppress("DEPRECATION")
            val uri = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
            }
            // Que al girar la pantalla no se vuelva a leer la misma captura.
            intent.action = null
            if (uri == null) return
            ShareCapture.read(this, uri) { json ->
                pendingCapture = json
                flutterEngine?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).invokeMethod("onSharedCapture", null)
                }
            }
            return
        }
        if (intent.getStringExtra("action") == "edit_expense") {
            val amount = intent.getDoubleExtra("amount", 0.0)
            val merchant = intent.getStringExtra("merchant") ?: ""
            val provider = intent.getStringExtra("provider") ?: ""
            val type = intent.getStringExtra("type") ?: "gasto"
            val rawText = intent.getStringExtra("rawText") ?: ""

            // Validate inputs
            if (amount <= 0.0) return
            if (merchant.isBlank()) return

            // Send to Flutter to trigger the edit bottom sheet
            flutterEngine?.let { engine ->
                val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                channel.invokeMethod("onTransactionDetected", mapOf(
                    "amount" to amount,
                    "peerName" to merchant,
                    "provider" to provider,
                    "type" to type,
                    "rawText" to rawText
                ))
            }
        }
    }

    private fun isAccessibilityServiceEnabled(): Boolean {
        val service = "$packageName/${MyAccessibilityService::class.java.canonicalName}"
        val enabledServices = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        return enabledServices.contains(service)
    }
}
