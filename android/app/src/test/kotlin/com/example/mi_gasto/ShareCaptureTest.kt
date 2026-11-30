package com.example.mi_gasto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ShareCaptureTest {
    @Test fun laCajaPasaAFraccionesConLaYDesdeAbajo() {
        val box = ShareCapture.normalize(listOf(ShareCapture.Line(" S/ 30 ", 100, 400, 300, 500)), 1000, 2000).single()
        assertEquals("S/ 30", box.text)
        assertEquals(0.1, box.minX, 1e-9)
        assertEquals(0.3, box.maxX, 1e-9)
        // Centro en y = 450 px de 2000 desde arriba → 0.775 desde abajo.
        assertEquals(0.775, box.midY, 1e-9)
        assertEquals(0.05, box.height, 1e-9)
    }

    @Test fun lasLineasVaciasOUnaImagenSinTamanoNoDanCajas() {
        assertTrue(ShareCapture.normalize(listOf(ShareCapture.Line("  ", 0, 0, 10, 10)), 100, 100).isEmpty())
        assertTrue(ShareCapture.normalize(listOf(ShareCapture.Line("Yape", 0, 0, 10, 10)), 0, 100).isEmpty())
    }
}
