package com.example.mi_gasto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ScreenTextTest {
    @Test fun elMontoDeYapeSinSolRecuperaElSimboloDeLaDescripcion() {
        assertEquals("S/ 0.10", ScreenText.of("0.10", "0.10 soles"))
        assertEquals("S/ 569", ScreenText.of("569", "569 soles"))
        assertEquals("S/ 1,250.50", ScreenText.of("1,250.50", "1,250.50 soles"))
        assertEquals("US$ 20.00", ScreenText.of("20.00", "20.00 dólares"))
    }

    @Test fun losDemasTextosQuedanIgual() {
        assertEquals("¡Yapeaste!", ScreenText.of("¡Yapeaste!", null))
        assertEquals("Plin", ScreenText.of("Plin", ""))
        // La descripción no cambia un texto que no es ese número.
        assertEquals("Nro. de operación", ScreenText.of("Nro. de operación", "5 soles"))
        assertEquals("S/ 30", ScreenText.of("S/ 30", "30 soles"))
    }

    @Test fun elSolDibujadoComoTextoAparteNoSeRepite() {
        val out = StringBuilder("¡Yapeaste! S/")
        ScreenText.append(out, "S/ 0.20")
        ScreenText.append(out, "Ana Pérez")
        assertEquals("¡Yapeaste! S/ 0.20 Ana Pérez", out.toString())
    }

    @Test fun sinTextoNoHayNada() {
        assertNull(ScreenText.of(null, "Compartir"))
        assertNull(ScreenText.of("  ", "0.10 soles"))
    }
}
