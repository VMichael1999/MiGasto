package com.example.mi_gasto

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Cola de pagos detectados por el código nativo. Flutter es el único que escribe
 * en la base de datos: la vacía con `takeNativeQueue` al abrir la app, al volver
 * a ella y cada vez que se guarda algo, así nada se pierde aunque la app esté
 * cerrada cuando llega el pago.
 */
object NativeQueue {
    private const val PREFS = "FlutterSharedPreferences"
    private const val KEY_QUEUE = "flutter.migasto_native_queue"
    private const val KEY_PROVIDERS = "flutter.migasto_providers_enabled_v2"
    private const val KEY_AUTO_INCOME = "flutter.migasto_auto_save_income"
    private const val KEY_AUTO_EXPENSE = "flutter.migasto_auto_save_expense"
    private const val KEY_CAPTURE = "flutter.migasto_capture_mode"
    private const val KEY_ALIASES = "flutter.migasto_aliases_v1"
    private const val KEY_OVERRIDES = "flutter.migasto_category_overrides_v2"
    private const val KEY_HIDDEN = "flutter.migasto_hidden_notifications"
    private val lock = Any()

    /** Pago leído al momento: ya pasó por los frenos de duplicados nativos. */
    const val ORIGIN_ANDROID = "android"

    /**
     * Pago recuperado al reconectarse el lector de notificaciones: pudo llegar antes por
     * accesibilidad, así que Flutter lo compara con lo que ya está guardado.
     */
    const val ORIGIN_RECOVERED = "android_recuperado"

    /** Agrega un pago. `confirmed` false lo deja pendiente. */
    fun enqueue(
        context: Context,
        amount: Double,
        peer: String,
        provider: String,
        type: String,
        rawText: String,
        confirmed: Boolean,
        ref: String? = null,
        at: Long = System.currentTimeMillis(),
        origin: String = ORIGIN_ANDROID,
        currency: String = "PEN",
        /** Categoría que el usuario ya vio en la ventana flotante; sin ella, la app la sugiere. */
        category: String? = null,
    ) {
        val item = JSONObject().apply {
            // Con `ref`, Flutter usa ese id para el movimiento y la notificación puede referirse a él.
            if (ref != null) put("id", ref)
            put("amount", amount)
            put("peer", peer)
            put("provider", provider)
            put("type", type)
            put("rawText", rawText)
            put("confirmed", confirmed)
            // Lo que llega de Android ya pasó por los frenos de duplicados nativos.
            put("origin", origin)
            put("at", at)
            // En dólares, Flutter lo convierte a soles con el tipo de cambio del día.
            if (currency != "PEN") put("currency", currency)
            if (category != null) put("category", category)
        }
        synchronized(lock) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val array = try {
                JSONArray(prefs.getString(KEY_QUEUE, "[]") ?: "[]")
            } catch (e: Exception) {
                JSONArray()
            }
            array.put(item)
            // commit(): se escribe antes de seguir, por si el proceso termina.
            prefs.edit().putString(KEY_QUEUE, array.toString()).commit()
        }
        // «Guardar dónde pagaste»: la ubicación llega aparte, en unos segundos.
        if (ref != null) PaymentLocation.capture(context, ref, type, at)
    }

    /** Dónde se hizo el gasto [ref]: Flutter la agrega al movimiento. */
    fun enqueueLocation(context: Context, ref: String, latitude: Double, longitude: Double, accuracy: Double?) {
        val item = JSONObject().apply {
            put("action", "location")
            put("id", ref)
            put("latitude", latitude)
            put("longitude", longitude)
            if (accuracy != null) put("accuracy", accuracy)
            put("at", System.currentTimeMillis())
        }
        synchronized(lock) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val array = try {
                JSONArray(prefs.getString(KEY_QUEUE, "[]") ?: "[]")
            } catch (e: Exception) {
                JSONArray()
            }
            array.put(item)
            prefs.edit().putString(KEY_QUEUE, array.toString()).commit()
        }
    }

    /**
     * Pide a Flutter confirmar ("confirm"), descartar ("discard") o cambiar la categoría
     * ("category", con [category]) del movimiento [ref].
     */
    fun enqueueAction(context: Context, action: String, ref: String, category: String? = null) {
        val item = JSONObject().apply {
            put("action", action)
            put("id", ref)
            if (category != null) put("category", category)
            put("at", System.currentTimeMillis())
        }
        synchronized(lock) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val array = try {
                JSONArray(prefs.getString(KEY_QUEUE, "[]") ?: "[]")
            } catch (e: Exception) {
                JSONArray()
            }
            array.put(item)
            prefs.edit().putString(KEY_QUEUE, array.toString()).commit()
        }
    }

    /**
     * Anota un aviso que Android ocultó y que MiGasto no pudo leer: `{"count": n, "last": ms,
     * "app": "Yape"}`. Flutter lo muestra en Resumen.
     */
    fun recordHidden(context: Context, appLabel: String, at: Long) {
        synchronized(lock) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val previous = try {
                JSONObject(prefs.getString(KEY_HIDDEN, "{}") ?: "{}")
            } catch (e: Exception) {
                JSONObject()
            }
            val item = JSONObject().apply {
                put("count", previous.optInt("count", 0) + 1)
                put("last", at)
                put("app", appLabel)
            }
            prefs.edit().putString(KEY_HIDDEN, item.toString()).commit()
        }
    }

    /** Devuelve la cola como JSON y la vacía. */
    fun take(context: Context): String = synchronized(lock) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
        prefs.edit().remove(KEY_QUEUE).commit()
        raw
    }

    /** Si la fuente está activada en Ajustes (por defecto sí). */
    fun isProviderEnabled(context: Context, provider: String): Boolean {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_PROVIDERS, null)
            ?: return true
        return try {
            JSONObject(raw).optBoolean(provider, true)
        } catch (e: Exception) {
            true
        }
    }

    /** Modo captura (Ajustes; por defecto apagado): guarda los textos para mejorar la lectura. */
    fun captureEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_CAPTURE, false)

    /** Si los ingresos se guardan solos (Ajustes; por defecto no). */
    fun autoSaveIncome(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_AUTO_INCOME, false)

    /**
     * Si los gastos se guardan solos cuando no se ve la ventana flotante (Ajustes; por defecto
     * no: quedan por confirmar).
     */
    fun autoSaveExpense(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_AUTO_EXPENSE, false)

    /** Nombre con el que el usuario quiere ver a [merchant]; si no puso uno, el original. */
    fun displayName(context: Context, merchant: String): String {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_ALIASES, null)
            ?: return merchant
        return try {
            // Misma clave que `aliasKey` en Dart: minúsculas, sin espacios de más.
            val key = merchant.lowercase().trim().replace(Regex("\\s+"), " ")
            JSONObject(raw).optString(key, "").trim().ifEmpty { merchant }
        } catch (e: Exception) {
            merchant
        }
    }

    /** Categorías que el usuario cambió a mano: comercio en minúsculas -> categoría. */
    fun categoryOverrides(context: Context): Map<String, String> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_OVERRIDES, null)
            ?: return emptyMap()
        return try {
            val json = JSONObject(raw)
            json.keys().asSequence().associateWith { json.getString(it) }
        } catch (e: Exception) {
            emptyMap()
        }
    }
}
