package com.example.mi_gasto

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PaymentLocationTest {
    private val now = 1_800_000_000_000L

    @Test fun unGastoRecienHechoConElAjusteYElPermisoLlevaUbicacion() {
        assertTrue(PaymentLocation.shouldCapture("gasto", enabled = true, permitted = true, at = now - 5_000, now = now))
    }

    @Test fun unIngresoNuncaLlevaUbicacion() {
        assertFalse(PaymentLocation.shouldCapture("ingreso", enabled = true, permitted = true, at = now, now = now))
    }

    @Test fun sinElAjusteOSinElPermisoNoSeToma() {
        assertFalse(PaymentLocation.shouldCapture("gasto", enabled = false, permitted = true, at = now, now = now))
        assertFalse(PaymentLocation.shouldCapture("gasto", enabled = true, permitted = false, at = now, now = now))
    }

    @Test fun unPagoLeidoTardeNoTomaLaUbicacionDeAhora() {
        val late = now - PaymentLocation.MAX_PAYMENT_AGE_MS - 1
        assertFalse(PaymentLocation.shouldCapture("gasto", enabled = true, permitted = true, at = late, now = now))
    }

    @Test fun laUltimaUbicacionSirveSiEsRecienteYPrecisa() {
        assertTrue(PaymentLocation.isUsableFix(now - 30_000, 25f, now))
        assertFalse(PaymentLocation.isUsableFix(now - PaymentLocation.MAX_FIX_AGE_MS - 1, 25f, now))
        assertFalse(PaymentLocation.isUsableFix(now - 30_000, 800f, now))
        assertFalse(PaymentLocation.isUsableFix(now - 30_000, null, now))
    }
}
