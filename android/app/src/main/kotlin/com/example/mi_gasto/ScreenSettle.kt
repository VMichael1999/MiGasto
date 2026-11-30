package com.example.mi_gasto

/**
 * Cuándo leer una pantalla que está cambiando. La constancia de Yape se dibuja por partes (el
 * monto, después el nombre, después los datos de la transacción) y en un teléfono de gama baja
 * eso tarda: se lee cuando lleva [QUIET_MS] sin cambiar y, si no para de cambiar (una animación),
 * igual a los [MAX_WAIT_MS] del primer cambio.
 */
object ScreenSettle {
    const val QUIET_MS = 350L
    const val MAX_WAIT_MS = 1500L

    /** Cuánto esperar desde [now] si los cambios empezaron en [burstStart]. */
    fun delay(burstStart: Long, now: Long): Long =
        minOf(QUIET_MS, MAX_WAIT_MS - (now - burstStart)).coerceAtLeast(0L)
}
