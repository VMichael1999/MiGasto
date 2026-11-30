package com.example.mi_gasto

import java.util.Calendar
import java.util.TimeZone

/**
 * Los datos de una constancia que la ventana flotante y el aviso muestran además del monto y el
 * nombre: a qué billetera o banco llegó («Plin»), el celular oculto («*** *** 277»), el número de
 * operación y la fecha y hora impresas. Cada uno es `null` si el texto no lo trae (un aviso del
 * BBVA no tiene celular ni destino).
 */
data class ReceiptDetails(
    val destination: String? = null,
    val phone: String? = null,
    val operation: String? = null,
    /** Fecha y hora de la constancia en milisegundos. */
    val at: Long? = null,
) {
    val isEmpty get() = destination == null && phone == null && operation == null && at == null

    /** Las reglas de `reader_rules.json` que sacan cada dato. */
    class Patterns(destination: String?, phone: String?, operation: String?) {
        private fun compile(p: String?) = p?.takeIf { it.isNotEmpty() }?.let { Regex(it, RegexOption.IGNORE_CASE) }
        val destination = compile(destination)
        val phone = compile(phone)
        val operation = compile(operation)
    }

    companion object {
        fun read(text: String, patterns: Patterns, zone: TimeZone = TimeZone.getDefault()) = ReceiptDetails(
            destination = patterns.destination?.find(text)?.groupValues?.get(1)?.trim()?.takeIf { it.isNotEmpty() },
            phone = patterns.phone?.find(text)?.groupValues?.get(1)?.replace(Regex("\\s+"), " ")?.trim(),
            operation = patterns.operation?.find(text)?.groupValues?.get(1),
            at = ReceiptTime.parse(text, zone),
        )

        private val months = listOf("ene.", "feb.", "mar.", "abr.", "may.", "jun.", "jul.", "ago.", "set.", "oct.", "nov.", "dic.")

        /**
         * «29 nov. · 11:35 p. m.», como lo escribe Yape. Se arma a mano para que no cambie según
         * la versión de Android ni el idioma del teléfono.
         */
        fun formatWhen(millis: Long, zone: TimeZone = TimeZone.getDefault()): String {
            val c = Calendar.getInstance(zone).apply { timeInMillis = millis }
            val hour24 = c.get(Calendar.HOUR_OF_DAY)
            val hour = if (hour24 % 12 == 0) 12 else hour24 % 12
            val half = if (hour24 < 12) "a. m." else "p. m."
            val minute = c.get(Calendar.MINUTE).toString().padStart(2, '0')
            return "${c.get(Calendar.DAY_OF_MONTH)} ${months[c.get(Calendar.MONTH)]} · $hour:$minute $half"
        }
    }
}
