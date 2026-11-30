package com.example.mi_gasto

import android.app.Activity
import android.graphics.Color
import android.os.Bundle
import android.util.TypedValue
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * Solo en debug: dibuja un widget en varios tamaños (dp), con los datos que dejó la app, para
 * revisar cada diseño sin arrastrar el widget en el launcher.
 *
 * `adb shell am start -n com.migasto.co/com.example.mi_gasto.WidgetGalleryActivity
 *   --es widget summary --es sizes 92x130,185x130`
 */
class WidgetGalleryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val widget: MiGastoWidget = when (intent.getStringExtra("widget")) {
            "recent" -> RecentWidget()
            "quick" -> QuickAddWidget()
            else -> SummaryWidget()
        }
        val sizes = (intent.getStringExtra("sizes") ?: "92x130,185x130,370x130,185x275,370x282")
            .split(",").mapNotNull { s -> s.split("x").takeIf { it.size == 2 }?.let { it[0].toFloat() to it[1].toFloat() } }
        val density = resources.displayMetrics.density
        fun dp(v: Float) = (v * density).toInt()

        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16f), dp(40f), dp(16f), dp(24f))
        }
        // De a dos por fila mientras entren en el ancho de la pantalla.
        val screen = resources.displayMetrics.widthPixels / density - 32f
        var row: LinearLayout? = null
        var used = 0f
        for ((w, h) in sizes) {
            if (row == null || used + w + 12f > screen) {
                row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
                column.addView(row)
                used = 0f
            }
            val cell = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, 0, dp(12f), dp(14f))
            }
            cell.addView(TextView(this).apply {
                text = "${w.toInt()} × ${h.toInt()} dp"
                setTextColor(Color.LTGRAY)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            })
            val frame = FrameLayout(this)
            frame.addView(widget.preview(this, w, h).apply(this, frame))
            cell.addView(frame, LinearLayout.LayoutParams(dp(w), dp(h)))
            row.addView(cell, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            used += w + 12f
        }
        setContentView(ScrollView(this).apply {
            setBackgroundColor(Color.rgb(46, 70, 52))
            addView(column)
        })
    }
}
