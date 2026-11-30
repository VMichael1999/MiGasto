package com.example.mi_gasto

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.util.Locale

/**
 * Avisos de MiGasto cuando la ventana flotante no se puede ver: pantalla apagada o
 * bloqueada, o sin el permiso "Mostrar sobre otras apps".
 *
 * - Gasto o ingreso por confirmar: canal con sonido ("Pagos detectados").
 * - Gasto o ingreso ya guardado (con «Guardar … solos»): canal silencioso ("Pagos guardados").
 * - En la pantalla bloqueada se oculta el monto y el nombre, salvo que el usuario lo permita.
 */
object PaymentNotifier {
    private const val PREFS = "FlutterSharedPreferences"
    private const val KEY_SHOW_LOCKED = "flutter.migasto_show_amount_locked"
    private const val CHANNEL_DETECTED = "pagos_detectados"
    private const val CHANNEL_SAVED = "pagos_guardados"
    private const val TAG = "PaymentNotifier"

    /** La ventana flotante se puede ver: permiso, pantalla encendida y teléfono desbloqueado. */
    fun canShowOverlay(context: Context): Boolean {
        val overlayOk = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)
        if (!overlayOk) return false
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return power.isInteractive && !keyguard.isKeyguardLocked
    }

    fun canNotify(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return false
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    private fun showAmountOnLockScreen(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_SHOW_LOCKED, false)

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_DETECTED, "Pagos detectados", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Gastos e ingresos que esperan tu confirmación"
                lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_SAVED, "Pagos guardados", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Pagos que MiGasto ya guardó, en silencio"
                lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            },
        )
    }

    private fun sourceName(provider: String) = when (provider) {
        "yape" -> "Yape"
        "plin" -> "Plin"
        "googlePay" -> "Google Wallet"
        "lemon" -> "Lemon"
        "transferencia" -> "Transferencia"
        "tarjeta" -> "Tarjeta"
        else -> "Manual"
    }

    /** Abre en MiGasto el detalle del movimiento [ref] (`migasto://movement/<id>`), para revisarlo o editarlo. */
    fun movementIntent(context: Context, ref: String): android.content.Intent =
        android.content.Intent(context, MainActivity::class.java)
            .setAction(android.content.Intent.ACTION_VIEW)
            .setData(android.net.Uri.parse("migasto://movement/${android.net.Uri.encode(ref)}"))
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)

    private fun actionIntent(context: Context, action: String, ref: String, notificationId: Int, requestCode: Int): PendingIntent {
        val intent = android.content.Intent(context, PaymentActionReceiver::class.java).apply {
            this.action = action
            putExtra(PaymentActionReceiver.EXTRA_REF, ref)
            putExtra(PaymentActionReceiver.EXTRA_NOTIFICATION_ID, notificationId)
        }
        return PendingIntent.getBroadcast(context, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /**
     * Android ocultó el contenido de un aviso de [appLabel] (Android 15 o más, avisos que parecen
     * traer un código) y MiGasto no pudo leerlo: puede ser un pago que no quedó registrado.
     */
    fun notifyHidden(context: Context, appLabel: String, accessibilityOn: Boolean) {
        if (!canNotify(context)) return
        ensureChannels(context)
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
            flags = android.content.Intent.FLAG_ACTIVITY_NEW_TASK or android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = open?.let {
            PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val text = if (accessibilityOn) {
            "Puede ser un pago. Revísalo en $appLabel y, si falta, regístralo con el botón +."
        } else {
            "Puede ser un pago. Con «Lectura de pantalla» activa, MiGasto lo lee aunque Android lo oculte."
        }
        val builder = NotificationCompat.Builder(context, CHANNEL_DETECTED)
            .setSmallIcon(R.drawable.ic_stat_boleta)
            .setContentTitle("Android ocultó un aviso de $appLabel")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
        try {
            NotificationManagerCompat.from(context).notify(HIDDEN_NOTIFICATION_ID, builder.build())
        } catch (e: SecurityException) {
            Log.w(TAG, "el sistema rechazó la notificación", e)
        }
    }

    private const val HIDDEN_NOTIFICATION_ID = 7_301

    /**
     * Avisa de un pago detectado. [saved] indica si ya quedó guardado o espera confirmación.
     * Con [ref] (el id del movimiento pendiente) el aviso trae los botones «Guardar» e «Ignorar».
     */
    fun notify(
        context: Context,
        amount: Double,
        peer: String,
        provider: String,
        type: String,
        saved: Boolean,
        ref: String? = null,
        currency: String = "PEN",
        /**
         * El pago se leyó dentro de Yape o del banco: aunque ya esté guardado, se avisa arriba
         * (con «Deshacer») en vez de en silencio, porque la ventana flotante no se ve ahí.
         */
        headsUp: Boolean = false,
        /** Destino, celular oculto, operación y fecha de la constancia, si el texto los trae. */
        details: ReceiptDetails? = null,
    ) {
        if (!canNotify(context)) {
            Log.w(TAG, "sin permiso para publicar notificaciones")
            return
        }
        ensureChannels(context)

        val isIncome = type == "ingreso"
        val usd = currency == "USD"
        val money = String.format(Locale.US, if (usd) "US$ %,.2f" else "S/ %,.2f", amount)
        val title = when {
            usd && !saved -> "${if (isIncome) "Ingreso" else "Gasto"} en dólares por confirmar: $money"
            isIncome && saved -> "Ingreso guardado: $money"
            isIncome -> "Ingreso por confirmar: $money"
            saved -> "Gasto guardado: $money"
            else -> "Gasto por confirmar: $money"
        }
        val name = NativeQueue.displayName(context, peer)
        // «a Ana Pérez · Plin *** *** 277» y, debajo, «29 nov. · 11:35 p. m. · Op. 5485221».
        val where = listOfNotNull(details?.destination ?: sourceName(provider), details?.phone).joinToString(" ")
        val text = "${if (isIncome) "de" else "a"} $name · $where"
        val more = listOfNotNull(
            details?.at?.let { ReceiptDetails.formatWhen(it) },
            details?.operation?.let { "Op. $it" },
        ).joinToString(" · ")

        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
            flags = android.content.Intent.FLAG_ACTIVITY_NEW_TASK or android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val notificationId = (System.currentTimeMillis() % Int.MAX_VALUE).toInt()
        // Con [ref], tocar el aviso (o «Editar») abre ese pago en la app; si no, la app.
        val edit = ref?.let {
            PendingIntent.getActivity(
                context, notificationId * 2 + 2, movementIntent(context, it),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
        val contentIntent = edit ?: open?.let {
            PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        val loud = !saved || headsUp
        val channel = if (loud) CHANNEL_DETECTED else CHANNEL_SAVED
        val builder = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_stat_boleta)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(if (more.isEmpty()) text else "$text\n$more"))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(if (loud) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW)

        if (ref != null && !saved) {
            val requestBase = notificationId * 2
            builder.addAction(0, "Guardar", actionIntent(context, PaymentActionReceiver.ACTION_CONFIRM, ref, notificationId, requestBase))
            builder.addAction(0, "Ignorar", actionIntent(context, PaymentActionReceiver.ACTION_DISCARD, ref, notificationId, requestBase + 1))
        } else if (ref != null && headsUp) {
            // Ya guardado: se puede deshacer si no era un pago (o se registró de más).
            builder.addAction(0, "Deshacer", actionIntent(context, PaymentActionReceiver.ACTION_DISCARD, ref, notificationId, notificationId * 2 + 1))
        }
        if (edit != null && (saved && headsUp)) builder.addAction(0, "Editar", edit)

        if (showAmountOnLockScreen(context)) {
            builder.setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        } else {
            // En la pantalla bloqueada solo se ve que hubo un pago.
            builder.setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            builder.setPublicVersion(
                NotificationCompat.Builder(context, channel)
                    .setSmallIcon(R.drawable.ic_stat_boleta)
                    .setContentTitle("MiGasto")
                    .setContentText("Pago detectado")
                    .build(),
            )
        }

        try {
            NotificationManagerCompat.from(context).notify(notificationId, builder.build())
            Log.d(TAG, "notificación publicada en el canal $channel")
        } catch (e: SecurityException) {
            Log.w(TAG, "el sistema rechazó la notificación", e)
            // Sin permiso en este momento: no es esencial.
        }
    }
}
