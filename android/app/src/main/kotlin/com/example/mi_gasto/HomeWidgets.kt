package com.example.mi_gasto

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Widgets de la pantalla de inicio. Muestran lo que Flutter deja con `updateHomeWidgets`
 * (`WidgetSnapshot` en lib/shared/widget_snapshot.dart): no calculan nada, así las cifras son
 * las mismas que en Inicio y que en el iPhone. El diseño sigue las maquetas aprobadas
 * («Widgets MiGasto»): sin logo, saldo anclado abajo y anillo del mes. Los widgets de Android no
 * pueden usar fuentes de la app, así que van con la del sistema en los mismos pesos.
 */
object HomeWidgets {
    private const val PREFS = "migasto_widgets"
    private const val KEY = "snapshot"

    /** Guarda lo que mandó Flutter y repinta todos los widgets puestos. */
    fun save(context: Context, json: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json).apply()
        updateAll(context)
    }

    fun load(context: Context): Snapshot? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)?.let { Snapshot.parse(it) }

    fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        for (provider in listOf(SummaryWidget::class.java, RecentWidget::class.java, QuickAddWidget::class.java)) {
            val ids = manager.getAppWidgetIds(ComponentName(context, provider))
            if (ids.isEmpty()) continue
            context.sendBroadcast(
                Intent(context, provider)
                    .setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                    .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
            )
        }
    }

    /**
     * El enlace con la pantalla en la ruta y no en el «host»: `migasto://movements` pasa a
     * `migasto:///movements`. Si MiGasto estaba cerrada, Flutter abre la app con un enlace sin
     * ruta como «/?» (go_router descarta el resto) y salía «Page Not Found».
     */
    fun linkUri(link: String): Uri = Uri.parse(link.replaceFirst("migasto://", "migasto:///"))

    /** Abre MiGasto en la pantalla del enlace (`migasto://new`, `migasto://movement/<id>`…). */
    fun open(context: Context, link: String): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .setData(linkUri(link))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(
            context, link.hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * Elige las vistas según el tamaño: en Android 12 o más se le dan todas al sistema y él usa
     * la que entra; antes se usa el tamaño que informa el launcher.
     */
    fun sized(options: Bundle?, variants: List<Pair<SizeF, RemoteViews>>): RemoteViews {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return RemoteViews(variants.toMap())
        val width = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) ?: 0
        val height = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT) ?: 0
        if (width == 0 && height == 0) return variants.last().second
        return pick(variants.map { it.first }, width.toFloat(), height.toFloat())?.let { i -> variants[i].second }
            ?: variants.first().second
    }

    /**
     * El diseño que usa Android 12 o más para un widget de [width] × [height] dp: de los que
     * entran, el más cercano a ese tamaño; si ninguno entra, el más chico. Devuelve su posición.
     */
    fun pick(sizes: List<SizeF>, width: Float, height: Float): Int? {
        if (sizes.isEmpty()) return null
        val fits = sizes.indices.filter { sizes[it].width <= width && sizes[it].height <= height }
        if (fits.isEmpty()) return sizes.indices.minByOrNull { sizes[it].width * sizes[it].height }
        return fits.minByOrNull {
            val dw = width - sizes[it].width
            val dh = height - sizes[it].height
            dw * dw + dh * dh
        }
    }

    /** El anillo del mes, dibujado (RemoteViews no deja dibujar): pista tenue y avance redondeado. */
    fun ring(context: Context, percent: Int, sizeDp: Float, strokeDp: Float, dashed: Boolean = false): Bitmap {
        val density = context.resources.displayMetrics.density
        val size = (sizeDp * density).toInt().coerceAtLeast(1)
        val stroke = strokeDp * density
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val rect = RectF(stroke / 2, stroke / 2, size - stroke / 2, size - stroke / 2)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = stroke
            color = Color.argb(64, 255, 255, 255)
            if (dashed) pathEffect = DashPathEffect(floatArrayOf(4 * density, 5 * density), 0f)
        }
        canvas.drawArc(rect, 0f, 360f, false, paint)
        if (!dashed && percent > 0) {
            paint.pathEffect = null
            paint.color = Color.WHITE
            paint.strokeCap = Paint.Cap.ROUND
            canvas.drawArc(rect, -90f, 360f * percent.coerceIn(0, 100) / 100f, false, paint)
        }
        return bitmap
    }

    /**
     * Barras de los últimos 7 días (la de hoy en blanco, las demás tenues). Se dibuja en un tamaño
     * de referencia y el widget la estira a lo ancho y alto libres; un día sin gastos deja una
     * marca baja para que se lea como «0», no como un hueco.
     */
    fun weekChart(context: Context, values: List<Double>, widthDp: Float = 280f, heightDp: Float = 64f): Bitmap {
        val density = context.resources.displayMetrics.density
        val w = (widthDp * density).toInt().coerceAtLeast(1)
        val h = (heightDp * density).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val days = values.takeLast(7).let { List(7 - it.size) { 0.0 } + it }
        val max = days.maxOrNull()?.takeIf { it > 0 } ?: 1.0
        val slot = w / 7f
        val bar = slot * 0.58f
        val radius = 4 * density
        val floor = 3 * density
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        days.forEachIndexed { i, v ->
            val top = h - maxOf(floor, (v / max).toFloat() * h)
            val left = i * slot + (slot - bar) / 2
            paint.color = if (i == 6) Color.WHITE else Color.argb(92, 255, 255, 255)
            canvas.drawRoundRect(RectF(left, top, left + bar, h.toFloat() + radius), radius, radius, paint)
        }
        return bitmap
    }

    /** «S/ 16,056.54» con «S/» y los decimales más chicos y tenues, como en Inicio. */
    fun balance(data: Snapshot): CharSequence {
        val text = SpannableStringBuilder()
        val faint = Color.argb(204, 255, 255, 255)
        fun part(value: String, scale: Float?) {
            val start = text.length
            text.append(value)
            if (scale != null) {
                text.setSpan(RelativeSizeSpan(scale), start, text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                text.setSpan(ForegroundColorSpan(faint), start, text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        part("${data.balanceSign}S/ ", 0.52f)
        part(data.balanceInt, null)
        part(data.balanceDec, 0.6f)
        return text
    }

    fun parseColor(hex: String, fallback: Int): Int = try {
        Color.parseColor(hex)
    } catch (e: IllegalArgumentException) {
        fallback
    }

    /** Ícono de cada categoría, el mismo dibujo que en la app. */
    fun categoryIcon(icon: String): Int = when (icon) {
        "alimentacion" -> R.drawable.widget_cat_alimentacion
        "transporte" -> R.drawable.widget_cat_transporte
        "servicios" -> R.drawable.widget_cat_servicios
        "compras" -> R.drawable.widget_cat_compras
        "entretenimiento" -> R.drawable.widget_cat_entretenimiento
        "sueldo" -> R.drawable.widget_cat_sueldo
        "transferenciaRecibida", "propia" -> R.drawable.widget_cat_propia
        "venta" -> R.drawable.widget_cat_venta
        "otrosIngresos" -> R.drawable.widget_cat_otros_ingresos
        else -> R.drawable.widget_cat_otros
    }

    /** «HOY», «AYER» o «DOM 22 NOV», según la fecha del teléfono (no la del resumen). */
    fun dayLabel(key: String, now: Date = Date()): String {
        val date = try {
            SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(key)
        } catch (e: Exception) {
            null
        } ?: return key.uppercase()
        val day = Calendar.getInstance().apply { time = date }
        val today = Calendar.getInstance().apply { time = now }
        fun same(a: Calendar, b: Calendar) = a.get(Calendar.YEAR) == b.get(Calendar.YEAR) && a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR)
        if (same(day, today)) return "HOY"
        today.add(Calendar.DAY_OF_YEAR, -1)
        if (same(day, today)) return "AYER"
        return SimpleDateFormat("EEE d MMM", Locale("es", "PE")).format(date).replace(".", "").uppercase()
    }
}

/** Lo que muestran los widgets (el JSON de `WidgetSnapshot`). */
data class Snapshot(
    val monthKey: String,
    val month: String,
    val monthShort: String,
    val balanceSign: String,
    val balanceInt: String,
    val balanceDec: String,
    val negative: Boolean,
    val income: String,
    val spent: String,
    val todaySpent: String,
    val percent: Int,
    val pending: Int,
    val recent: List<Movement>,
    val days: Map<String, String>,
    /** Gastos de los últimos 7 días, de hace 6 días a hoy: inicial del día y monto. */
    val week: List<Pair<String, Double>> = emptyList(),
    val weekTotal: String = "S/ 0.00",
    /** Las categorías con más gasto del mes (hasta 3). */
    val topCategories: List<TopCategory> = emptyList(),
) {
    data class TopCategory(val name: String, val amount: String, val share: Double)

    data class Movement(
        val id: String,
        val title: String,
        val subtitle: String,
        val amount: String,
        val kind: String,
        val icon: String,
        val color: String,
        val pending: Boolean,
        val day: String,
    )

    /** Si el resumen es de un mes anterior (no se abrió la app desde entonces). */
    fun isFromAnotherMonth(now: Date = Date()): Boolean =
        monthKey.isNotEmpty() && monthKey != SimpleDateFormat("yyyy-MM", Locale.US).format(now)

    companion object {
        /** `null` si no hay datos o son de un formato anterior (la app los reenvía al abrirse). */
        fun parse(json: String): Snapshot? = try {
            val o = JSONObject(json)
            if (o.optInt("v") < 2) {
                null
            } else {
                val list = o.optJSONArray("recent")
                val days = o.optJSONObject("days")
                Snapshot(
                    monthKey = o.optString("monthKey"),
                    month = o.optString("month"),
                    monthShort = o.optString("monthShort"),
                    balanceSign = o.optString("balanceSign"),
                    balanceInt = o.optString("balanceInt", "0"),
                    balanceDec = o.optString("balanceDec", ".00"),
                    negative = o.optBoolean("negative"),
                    income = o.optString("income", "S/ 0.00"),
                    spent = o.optString("spent", "S/ 0.00"),
                    todaySpent = o.optString("todaySpent", "S/ 0.00"),
                    percent = o.optInt("percent", 0).coerceIn(0, 100),
                    pending = o.optInt("pending", 0),
                    recent = (0 until (list?.length() ?: 0)).mapNotNull { i ->
                        list?.optJSONObject(i)?.let {
                            Movement(
                                id = it.optString("id"),
                                title = it.optString("title"),
                                subtitle = it.optString("subtitle"),
                                amount = it.optString("amount"),
                                kind = it.optString("kind"),
                                icon = it.optString("icon"),
                                color = it.optString("color"),
                                pending = it.optBoolean("pending"),
                                day = it.optString("day"),
                            )
                        }
                    },
                    days = days?.keys()?.asSequence()?.associateWith { days.optString(it) }.orEmpty(),
                    week = o.optJSONArray("week")?.let { w ->
                        (0 until w.length()).mapNotNull { i ->
                            w.optJSONObject(i)?.let { it.optString("label") to it.optDouble("amount", 0.0) }
                        }
                    }.orEmpty(),
                    weekTotal = o.optString("weekTotal", "S/ 0.00"),
                    topCategories = o.optJSONArray("topCategories")?.let { c ->
                        (0 until c.length()).mapNotNull { i ->
                            c.optJSONObject(i)?.let {
                                TopCategory(it.optString("name"), it.optString("amount"), it.optDouble("share", 0.0))
                            }
                        }
                    }.orEmpty(),
                )
            }
        } catch (e: Exception) {
            null
        }
    }
}

/** Base: repinta al agregarse, al actualizarse y al cambiar de tamaño (Android 11 o menos). */
abstract class MiGastoWidget : AppWidgetProvider() {
    /** Un diseño por tamaño mínimo (dp), de menor a mayor. */
    abstract fun variants(context: Context, data: Snapshot?): List<Pair<SizeF, RemoteViews>>

    fun render(context: Context, options: Bundle?): RemoteViews =
        HomeWidgets.sized(options, variants(context, HomeWidgets.load(context)))

    /** El diseño que se ve en un widget de [widthDp] × [heightDp] (para revisarlos sin el launcher). */
    fun preview(context: Context, widthDp: Float, heightDp: Float): RemoteViews {
        val all = variants(context, HomeWidgets.load(context))
        return all[HomeWidgets.pick(all.map { it.first }, widthDp, heightDp) ?: 0].second
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, render(context, manager.getAppWidgetOptions(id)))
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        manager.updateAppWidget(id, render(context, options))
    }
}

/**
 * «Resumen del mes»: la tarjeta de balance de Inicio, con el anillo del mes. Tiene un diseño para
 * cada tamaño y cada uno llena todo el widget: al crecer se agrega lo siguiente que importa
 * (ingresos y gastos, la gráfica de 7 días, en qué se gastó) en vez de estirar el mismo contenido.
 */
class SummaryWidget : MiGastoWidget() {
    /** Qué lleva cada diseño. [minW] × [minH] (dp) es lo mínimo que necesita para verse entero. */
    private enum class Look(
        val layout: Int,
        val minW: Float,
        val minH: Float,
        val ringDp: Float = 0f,
        val caption: Boolean = true,
        /** Si el diseño trae el ícono de «Toca para actualizar» junto a la leyenda. */
        val refresh: Boolean = true,
        val captionMonth: Boolean = true,
        val month: Month = Month.NONE,
        val flows: Boolean = false,
        val progress: Boolean = false,
        val progressLabel: Boolean = false,
        val week: Boolean = false,
        val cats: Boolean = false,
        /** Proporción aproximada de la gráfica en ese diseño (dp), para que las barras no se deformen. */
        val chart: SizeF = SizeF(280f, 64f),
    ) {
        MINI(R.layout.widget_summary_mini, 40f, 40f, refresh = false, captionMonth = false, month = Month.SHORT),
        TINY(R.layout.widget_summary_tiny, 40f, 110f, ringDp = 64f, caption = false, month = Month.SHORT),
        SLIM(R.layout.widget_summary_slim, 110f, 40f, ringDp = 38f, captionMonth = false),
        STRIP(R.layout.widget_summary_strip, 110f, 90f, progress = true, progressLabel = true),
        WIDE_SLIM(R.layout.widget_summary_wide_slim, 220f, 40f, flows = true),
        WIDE_STRIP(R.layout.widget_summary_wide_strip, 220f, 90f, flows = true, progress = true),
        SQUARE(R.layout.widget_summary_square, 110f, 160f, ringDp = 44f, captionMonth = false, month = Month.LONG, flows = true),
        SMALL(R.layout.widget_summary_small, 110f, 245f, ringDp = 48f, captionMonth = false, month = Month.LONG, flows = true, week = true, chart = SizeF(150f, 70f)),
        TALL(R.layout.widget_summary_tall, 110f, 380f, ringDp = 48f, captionMonth = false, month = Month.LONG, flows = true, week = true, cats = true, chart = SizeF(150f, 110f)),
        WIDE_COMPACT(R.layout.widget_summary_wide_compact, 220f, 150f, ringDp = 56f, flows = true, progress = true),
        MEDIUM(R.layout.widget_summary, 220f, 200f, ringDp = 58f, flows = true, week = true, chart = SizeF(300f, 110f)),
        LARGE(R.layout.widget_summary_large, 220f, 300f, ringDp = 62f, flows = true, week = true, cats = true, chart = SizeF(300f, 110f)),
    }

    private enum class Month { NONE, SHORT, LONG }

    override fun variants(context: Context, data: Snapshot?) =
        Look.values().sortedBy { it.minW * it.minH }.map { SizeF(it.minW, it.minH) to build(context, data, it) }

    private fun build(context: Context, data: Snapshot?, look: Look): RemoteViews {
        val views = RemoteViews(context.packageName, look.layout)
        views.setOnClickPendingIntent(android.R.id.background, HomeWidgets.open(context, "migasto://dashboard"))
        val hasRing = look.ringDp > 0f
        val stroke = look.ringDp / 9.5f

        if (data == null) {
            // Recién puesto: nada de «S/ 0.00» inventado. El diseño se ve completo, con rayas en
            // vez de montos, y el saldo pide abrir la app (así tampoco queda un hueco).
            if (hasRing) {
                views.setImageViewBitmap(R.id.ring, HomeWidgets.ring(context, 0, look.ringDp, stroke, dashed = true))
                views.setTextViewText(R.id.ring_text, "")
            }
            if (look.caption) {
                if (look.refresh) views.setViewVisibility(R.id.refresh, View.GONE)
                views.setTextViewText(R.id.caption, "Tu saldo aparece aquí")
                views.setTextColor(R.id.caption, context.getColor(R.color.widget_white_82))
            }
            views.setTextViewText(R.id.balance, "Abre MiGasto")
            if (look.month != Month.NONE) views.setTextViewText(R.id.month, "")
            if (look.flows) {
                views.setTextViewText(R.id.income, "—")
                views.setTextViewText(R.id.spent, "—")
            }
            if (look.progress) views.setProgressBar(R.id.progress, 100, 0, false)
            if (look.progressLabel) views.setTextViewText(R.id.progress_label, "Sin datos todavía")
            if (look.week) {
                views.setImageViewBitmap(R.id.week_chart, HomeWidgets.weekChart(context, List(7) { 0.0 }, look.chart.width, look.chart.height))
                views.setTextViewText(R.id.week_total, "—")
                val initials = "DLMMJVS"
                val day = java.util.Calendar.getInstance()
                day.add(java.util.Calendar.DAY_OF_YEAR, -6)
                weekLabels.forEach { id ->
                    views.setTextViewText(id, initials[day.get(java.util.Calendar.DAY_OF_WEEK) - 1].toString())
                    day.add(java.util.Calendar.DAY_OF_YEAR, 1)
                }
            }
            if (look.cats) views.setViewVisibility(R.id.cats, View.GONE)
            return views
        }

        val stale = data.isFromAnotherMonth()
        val dim = if (stale) 140 else 255
        if (hasRing) {
            views.setImageViewBitmap(R.id.ring, HomeWidgets.ring(context, data.percent, look.ringDp, stroke))
            views.setInt(R.id.ring, "setImageAlpha", dim)
            views.setTextViewText(R.id.ring_text, "${data.percent}%")
            views.setTextColor(R.id.ring_text, Color.argb(dim, 255, 255, 255))
        }
        views.setViewVisibility(R.id.balance, View.VISIBLE)
        views.setTextViewText(R.id.balance, HomeWidgets.balance(data))
        views.setTextColor(R.id.balance, Color.argb(if (stale) 153 else 255, 255, 255, 255))

        // «Disponible», «Te pasaste» o, con un mes viejo, «Toca para actualizar».
        if (look.caption) {
            if (look.refresh) views.setViewVisibility(R.id.refresh, if (stale) View.VISIBLE else View.GONE)
            val label = if (data.negative) "Te pasaste" else "Disponible"
            views.setTextViewText(
                R.id.caption,
                when {
                    stale -> "Toca para actualizar"
                    look.captionMonth -> "$label · ${data.month}"
                    else -> label
                },
            )
            views.setTextColor(R.id.caption, if (stale) Color.WHITE else context.getColor(R.color.widget_white_82))
        }
        when (look.month) {
            Month.SHORT -> views.setTextViewText(R.id.month, data.monthShort)
            Month.LONG -> views.setTextViewText(R.id.month, data.month)
            Month.NONE -> Unit
        }
        if (look.flows) {
            views.setViewVisibility(R.id.flows, View.VISIBLE)
            views.setTextViewText(R.id.income, data.income)
            views.setTextViewText(R.id.spent, data.spent)
        }
        if (look.progress) {
            views.setViewVisibility(R.id.progress, View.VISIBLE)
            views.setProgressBar(R.id.progress, 100, data.percent, false)
        }
        if (look.progressLabel) {
            views.setViewVisibility(R.id.progress_label, View.VISIBLE)
            views.setTextViewText(R.id.progress_label, "${data.percent}% disponible")
        }
        if (look.week) fillWeek(context, views, data, look.chart)
        if (look.cats) fillCategories(views, data)
        return views
    }

    private val weekLabels = listOf(R.id.week_l0, R.id.week_l1, R.id.week_l2, R.id.week_l3, R.id.week_l4, R.id.week_l5, R.id.week_l6)

    /** La gráfica de 7 días: barras dibujadas y, debajo, la inicial de cada día (hoy en blanco). */
    private fun fillWeek(context: Context, views: RemoteViews, data: Snapshot, chart: SizeF) {
        views.setViewVisibility(R.id.week, View.VISIBLE)
        views.setImageViewBitmap(R.id.week_chart, HomeWidgets.weekChart(context, data.week.map { it.second }, chart.width, chart.height))
        views.setTextViewText(R.id.week_total, data.weekTotal)
        val labels = data.week.map { it.first }.takeLast(7).let { List(7 - it.size) { "" } + it }
        weekLabels.forEachIndexed { i, id ->
            views.setTextViewText(id, labels[i])
            views.setTextColor(id, context.getColor(if (i == 6) android.R.color.white else R.color.widget_white_72))
        }
    }

    private val catRows = listOf(
        Triple(R.id.cat_row0, R.id.cat_name0, R.id.cat_amount0) to R.id.cat_bar0,
        Triple(R.id.cat_row1, R.id.cat_name1, R.id.cat_amount1) to R.id.cat_bar1,
        Triple(R.id.cat_row2, R.id.cat_name2, R.id.cat_amount2) to R.id.cat_bar2,
    )

    /** «En qué gastaste»: las categorías con más gasto del mes, con su parte del total. */
    private fun fillCategories(views: RemoteViews, data: Snapshot) {
        val top = data.topCategories
        // Sin gastos este mes no hay nada que repartir: la gráfica toma ese espacio.
        views.setViewVisibility(R.id.cats, if (top.isEmpty()) View.GONE else View.VISIBLE)
        catRows.forEachIndexed { i, (ids, bar) ->
            val c = top.getOrNull(i)
            views.setViewVisibility(ids.first, if (c == null) View.GONE else View.VISIBLE)
            if (c == null) return@forEachIndexed
            views.setTextViewText(ids.second, c.name)
            views.setTextViewText(ids.third, c.amount)
            views.setProgressBar(bar, 100, (c.share * 100).toInt().coerceIn(2, 100), false)
        }
    }
}

/**
 * «Últimos movimientos»: tantas filas como entren en el alto. Angosto, filas de una línea; ancho,
 * con la categoría debajo; alto, además el título de cada día y «Ver todos». Las filas visibles se
 * reparten todo el alto, así no queda espacio vacío abajo.
 */
class RecentWidget : MiGastoWidget() {
    private data class Slot(
        val slot: Int, val day: Int, val dayLabel: Int, val dayTotal: Int,
        val row: Int, val tile: Int, val icon: Int, val title: Int, val sub: Int, val amount: Int,
    )

    private val slots = listOf(
        Slot(R.id.slot1, R.id.day1, R.id.day1_label, R.id.day1_total, R.id.row1, R.id.row1_tile, R.id.row1_icon, R.id.row1_title, R.id.row1_sub, R.id.row1_amount),
        Slot(R.id.slot2, R.id.day2, R.id.day2_label, R.id.day2_total, R.id.row2, R.id.row2_tile, R.id.row2_icon, R.id.row2_title, R.id.row2_sub, R.id.row2_amount),
        Slot(R.id.slot3, R.id.day3, R.id.day3_label, R.id.day3_total, R.id.row3, R.id.row3_tile, R.id.row3_icon, R.id.row3_title, R.id.row3_sub, R.id.row3_amount),
        Slot(R.id.slot4, R.id.day4, R.id.day4_label, R.id.day4_total, R.id.row4, R.id.row4_tile, R.id.row4_icon, R.id.row4_title, R.id.row4_sub, R.id.row4_amount),
        Slot(R.id.slot5, R.id.day5, R.id.day5_label, R.id.day5_total, R.id.row5, R.id.row5_tile, R.id.row5_icon, R.id.row5_title, R.id.row5_sub, R.id.row5_amount),
        Slot(R.id.slot6, R.id.day6, R.id.day6_label, R.id.day6_total, R.id.row6, R.id.row6_tile, R.id.row6_icon, R.id.row6_title, R.id.row6_sub, R.id.row6_amount),
    )

    /**
     * Un tamaño: [rows] filas ([sub]: con la categoría debajo), [header] el título arriba. Con
     * [budgetDp], las filas que entren en ese alto con el título de cada día y «Ver todos».
     */
    private data class Look(
        val minW: Float, val minH: Float,
        val rows: Int = 0, val sub: Boolean = false, val header: Boolean = true, val budgetDp: Float? = null,
    )

    // Alto de cada pieza: bordes 28 dp, título 22, fila angosta 32, con categoría 40,
    // título del día 24 y «Ver todos» 46.
    private val looks = listOf(
        Look(110f, 40f, rows = 1, header = false),
        Look(110f, 110f, rows = 2),
        Look(110f, 145f, rows = 3),
        Look(110f, 175f, rows = 4),
        Look(110f, 210f, rows = 5),
        Look(110f, 240f, rows = 6),
        Look(220f, 64f, rows = 1, sub = true, header = false),
        Look(220f, 130f, rows = 2, sub = true),
        Look(220f, 170f, rows = 3, sub = true),
        Look(220f, 210f, rows = 4, sub = true),
        Look(220f, 250f, rows = 5, sub = true),
        Look(220f, 290f, sub = true, budgetDp = 194f),
        Look(220f, 370f, sub = true, budgetDp = 274f),
        Look(220f, 450f, sub = true, budgetDp = 354f),
    )

    override fun variants(context: Context, data: Snapshot?) =
        looks.sortedBy { it.minW * it.minH }.map { SizeF(it.minW, it.minH) to build(context, data, it) }

    private fun build(context: Context, data: Snapshot?, look: Look): RemoteViews {
        val budgetDp = look.budgetDp
        // Angosto: filas más compactas para que el nombre entre junto al monto.
        val narrow = look.minW < 220f
        val views = RemoteViews(context.packageName, if (narrow) R.layout.widget_recent_compact else R.layout.widget_recent)
        views.setOnClickPendingIntent(android.R.id.background, HomeWidgets.open(context, "migasto://movements"))
        views.setViewVisibility(R.id.header, if (look.header) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.title, if (look.sub) "Últimos movimientos" else "Movimientos")
        views.setTextViewTextSize(R.id.title, android.util.TypedValue.COMPLEX_UNIT_SP, if (budgetDp == null) 14f else 15f)

        val pending = data?.pending ?: 0
        views.setViewVisibility(R.id.pending, if (pending > 0) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.pending, if (pending == 1) "1 por confirmar" else "$pending por confirmar")

        val movements = data?.recent.orEmpty()
        val empty = movements.isEmpty()
        views.setViewVisibility(R.id.empty, if (empty) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.list, if (empty) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.more, if (!empty && budgetDp != null) View.VISIBLE else View.GONE)
        views.setOnClickPendingIntent(R.id.more, HomeWidgets.open(context, "migasto://movements"))
        if (data == null) {
            views.setTextViewText(R.id.empty_text, "Abre MiGasto para ver tus movimientos aquí")
            views.setViewVisibility(R.id.empty_button, View.GONE)
        } else {
            views.setTextViewText(R.id.empty_text, "Aún no hay movimientos este mes")
            views.setViewVisibility(R.id.empty_button, View.VISIBLE)
            views.setOnClickPendingIntent(R.id.empty_button, HomeWidgets.open(context, "migasto://new"))
        }

        // Filas que entran: 40 dp cada una, más 24 dp por el título de cada día nuevo.
        var used = 0f
        var lastDay: String? = null
        slots.forEachIndexed { i, s ->
            val m = movements.getOrNull(i)
            val newDay = budgetDp != null && m != null && m.day != lastDay
            val cost = if (budgetDp == null) 1f else 40f + if (newDay) 24f else 0f
            val fits = m != null && (if (budgetDp == null) i < look.rows else used + cost <= budgetDp)
            if (!fits || m == null) {
                views.setViewVisibility(s.slot, View.GONE)
                // Una vez que una no entra, tampoco las siguientes.
                used = Float.MAX_VALUE / 2
                return@forEachIndexed
            }
            used += cost
            lastDay = m.day
            views.setViewVisibility(s.slot, View.VISIBLE)
            views.setViewVisibility(s.day, if (newDay) View.VISIBLE else View.GONE)
            if (newDay) {
                views.setTextViewText(s.dayLabel, HomeWidgets.dayLabel(m.day))
                views.setTextViewText(s.dayTotal, data?.days?.get(m.day).orEmpty())
            }
            val tint = if (m.icon == "propia") context.getColor(R.color.widget_slate)
            else HomeWidgets.parseColor(m.color, context.getColor(R.color.widget_ink2))
            views.setInt(s.tile, "setColorFilter", tint)
            views.setInt(s.tile, "setImageAlpha", 41) // 16 %, como en la app
            views.setImageViewResource(s.icon, HomeWidgets.categoryIcon(m.icon))
            views.setInt(s.icon, "setColorFilter", tint)
            views.setTextViewText(s.title, m.title)
            views.setViewVisibility(s.sub, if (look.sub) View.VISIBLE else View.GONE)
            views.setTextViewText(s.sub, if (m.pending) "Por confirmar" else m.subtitle)
            views.setTextColor(s.sub, context.getColor(if (m.pending) R.color.widget_warn else R.color.widget_ink2))
            // En angosto, «−12.90» sin «S/»: el color ya dice si salió o entró.
            views.setTextViewText(s.amount, if (narrow) m.amount.replace("S/ ", "") else m.amount)
            views.setTextColor(s.amount, context.getColor(amountColor(m)))
            views.setOnClickPendingIntent(s.row, HomeWidgets.open(context, "migasto://movement/${Uri.encode(m.id)}"))
        }
        return views
    }

    /** Ingresos en verde, gastos en rojo; entre tus cuentas y lo que espera confirmación, en gris. */
    private fun amountColor(m: Snapshot.Movement): Int = when {
        m.pending -> R.color.widget_ink2
        m.kind == "ingreso" -> R.color.widget_up_text
        m.kind == "gasto" -> R.color.widget_down_text
        else -> R.color.widget_ink2
    }
}

/**
 * «Registrar»: un diseño por tamaño y los botones llenan el alto libre. 1 × 1, un solo botón de
 * gasto; angosto, lo gastado hoy y el botón; ancho, Gasto e Ingreso; grande, además el último
 * movimiento.
 */
class QuickAddWidget : MiGastoWidget() {
    private data class Look(
        val layout: Int, val minW: Float, val minH: Float,
        val today: Boolean = true, val income: Boolean = true, val last: Boolean = false,
    )

    private val looks = listOf(
        Look(R.layout.widget_quick_add_tiny, 40f, 40f, today = false, income = false),
        Look(R.layout.widget_quick_add_slim, 110f, 40f, today = false, income = false),
        Look(R.layout.widget_quick_add_strip, 110f, 90f, income = false),
        Look(R.layout.widget_quick_add_wide_slim, 220f, 40f),
        Look(R.layout.widget_quick_add_square, 110f, 160f),
        Look(R.layout.widget_quick_add, 220f, 110f),
        Look(R.layout.widget_quick_add_large, 220f, 200f, last = true),
    )

    override fun variants(context: Context, data: Snapshot?) =
        looks.sortedBy { it.minW * it.minH }.map { SizeF(it.minW, it.minH) to build(context, data, it) }

    private fun build(context: Context, data: Snapshot?, look: Look): RemoteViews =
        RemoteViews(context.packageName, look.layout).apply {
            setOnClickPendingIntent(R.id.expense, HomeWidgets.open(context, "migasto://new"))
            if (look.income) setOnClickPendingIntent(R.id.income, HomeWidgets.open(context, "migasto://new?type=ingreso"))
            if (look.today) {
                setTextViewText(R.id.today_label, if (data == null) "Registrar" else "Hoy gastaste")
                setViewVisibility(R.id.today, if (data == null) View.GONE else View.VISIBLE)
                setTextViewText(R.id.today, data?.todaySpent.orEmpty())
            }
            if (look.last) {
                val m = data?.recent?.firstOrNull()
                setViewVisibility(R.id.last, if (m == null) View.GONE else View.VISIBLE)
                if (m != null) setTextViewText(R.id.last_text, "${m.title} · ${m.amount.replace("S/ ", "")}")
            }
        }
}
