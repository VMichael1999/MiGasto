package com.example.mi_gasto

import org.junit.Assert.assertEquals
import org.junit.Test

class ScreenSettleTest {
    @Test fun seEsperaAQueLaPantallaDejeDeCambiar() {
        assertEquals(ScreenSettle.QUIET_MS, ScreenSettle.delay(burstStart = 1_000, now = 1_000))
        assertEquals(ScreenSettle.QUIET_MS, ScreenSettle.delay(burstStart = 1_000, now = 1_800))
    }

    @Test fun siNoParaDeCambiarSeLeeIgualAlRatoMaximo() {
        // A 1.3 s del primer cambio solo quedan 200 ms; pasado el máximo se lee ya.
        assertEquals(200L, ScreenSettle.delay(burstStart = 1_000, now = 2_300))
        assertEquals(0L, ScreenSettle.delay(burstStart = 1_000, now = 3_000))
    }
}
