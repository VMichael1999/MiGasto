package com.example.mi_gasto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Calendar
import java.util.TimeZone

class ReceiptDetailsTest {
    private val lima = TimeZone.getTimeZone("America/Lima")

    /** Las mismas reglas que usa la app, leídas de `assets/reader_rules.json`. */
    private val patterns: ReceiptDetails.Patterns by lazy {
        val json = File("../../assets/reader_rules.json").readText()
        fun rule(key: String): String {
            val m = Regex("\"$key\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"").find(json) ?: error("falta $key")
            return m.groupValues[1].replace("\\\\", "\\").replace("\\\"", "\"")
        }
        ReceiptDetails.Patterns(rule("destination"), rule("maskedPhone"), rule("operationId"))
    }

    private fun at(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        Calendar.getInstance(lima).apply {
            clear()
            set(year, month, day, hour, minute)
        }.timeInMillis

    @Test fun leeLaConstanciaDeYapeComoLaArmaLaLecturaDePantalla() {
        val text = "¡Yapeaste! S/ 0.10 Ana Pérez 29 nov. 2026 11:35 p. m. DATOS DE LA TRANSACCIÓN " +
            "Nro. de celular *** *** 277 Destino Plin Nro. de operación 5485221 Más en Yape"
        val d = ReceiptDetails.read(text, patterns, lima)
        assertEquals("Plin", d.destination)
        assertEquals("*** *** 277", d.phone)
        assertEquals("5485221", d.operation)
        assertEquals(at(2026, Calendar.NOVEMBER, 29, 23, 35), d.at)
    }

    @Test fun unAvisoSinConstanciaNoInventaDatos() {
        val d = ReceiptDetails.read("Consumo de S/ 48.90 en TOTTUS con tu tarjeta", patterns, lima)
        assertNull(d.destination)
        assertNull(d.phone)
        assertNull(d.operation)
        assertNull(d.at)
        assertTrue(d.isEmpty)
    }

    @Test fun elCelularSoloSeTomaOcultoNuncaCompleto() {
        assertNull(ReceiptDetails.read("Nro. de celular 987654321", patterns, lima).phone)
        assertEquals("••• ••• 482", ReceiptDetails.read("Celular: ••• ••• 482 Destino Yape", patterns, lima).phone)
    }

    @Test fun laFechaSeEscribeComoEnYape() {
        assertEquals("29 nov. · 11:35 p. m.", ReceiptDetails.formatWhen(at(2026, Calendar.NOVEMBER, 29, 23, 35), lima))
        assertEquals("1 oct. · 12:05 a. m.", ReceiptDetails.formatWhen(at(2026, Calendar.OCTOBER, 1, 0, 5), lima))
        assertEquals("3 ene. · 12:30 p. m.", ReceiptDetails.formatWhen(at(2027, Calendar.JANUARY, 3, 12, 30), lima))
    }
}
