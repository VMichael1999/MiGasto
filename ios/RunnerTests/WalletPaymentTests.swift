import XCTest
@testable import Runner

/// Pagos con Apple Pay que llegan por la automatización de Wallet («Registrar pago de Wallet» y
/// «Registrar movimiento»).
final class WalletPaymentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ text: String, autoSaveExpense: Bool) -> [String: Any] {
        let parsed = WalletTextParser.parse(text)
        return WalletPayment.item(amount: parsed.amount, merchant: parsed.merchant, card: parsed.card,
                                  rawText: "Apple Pay: \(text)", now: now, autoSaveExpense: autoSaveExpense)
    }

    func testRecienInstaladaElPagoQuedaPorConfirmar() {
        let i = item("Comercio: Tambo\nMonto: S/ 25.50\nTarjeta: Visa BBVA ···4821", autoSaveExpense: false)
        XCTAssertEqual(i["amount"] as? Double, 25.5)
        XCTAssertEqual(i["peer"] as? String, "Tambo")
        XCTAssertEqual(i["card"] as? String, "Visa BBVA ···4821")
        XCTAssertEqual(i["provider"] as? String, "tarjeta")
        XCTAssertEqual(i["type"] as? String, "gasto")
        XCTAssertEqual(i["channel"] as? String, "wallet")
        XCTAssertEqual(i["confirmed"] as? Bool, false)
        XCTAssertEqual(i["at"] as? Int, 1_800_000_000_000)
        XCTAssertEqual(WalletPayment.title(for: i), "Gasto por confirmar")
        XCTAssertEqual(WalletPayment.body(for: i), "S/ 25.50 · Tambo · Visa BBVA ···4821")
    }

    func testConGuardarGastosSolosQuedaGuardado() {
        let i = item("Comercio: Tambo\nMonto: S/ 25.50", autoSaveExpense: true)
        XCTAssertEqual(i["confirmed"] as? Bool, true)
        XCTAssertEqual(WalletPayment.title(for: i), "Gasto guardado")
        XCTAssertNil(i["card"])
        XCTAssertEqual(WalletPayment.body(for: i), "S/ 25.50 · Tambo")
    }

    func testSinMontoEsperaAunqueSeGuardenSolos() {
        let i = item("Tambo", autoSaveExpense: true)
        XCTAssertEqual(i["amount"] as? Double, 0)
        XCTAssertEqual(i["confirmed"] as? Bool, false)
        XCTAssertEqual(i["rawText"] as? String, "Apple Pay: Tambo")
        XCTAssertEqual(WalletPayment.title(for: i), "Pago con Apple Pay por completar")
        // El aviso dice cómo arreglar el atajo: casi siempre falta el campo Monto.
        XCTAssertTrue(WalletPayment.body(for: i).contains("Entrada de atajo › Monto"))
    }

    func testSinComercioUsaUnNombreGenerico() {
        let i = WalletPayment.item(amount: 10, merchant: "  ", card: " ", rawText: "", now: now, autoSaveExpense: false)
        XCTAssertEqual(i["peer"] as? String, "Pago con Apple Pay")
        XCTAssertNil(i["card"])
    }

    /// La «Entrada de atajo» como texto trae el comercio pero no el monto (el pago en Tottus).
    func testSoloElComercioQuedaPorCompletar() {
        let i = item("Tottus, Departamento de Lima", autoSaveExpense: false)
        XCTAssertEqual(i["amount"] as? Double, 0)
        XCTAssertEqual(i["peer"] as? String, "Tottus, Departamento de Lima")
    }

    func testElMontoSeLeeEnTodasSusFormas() {
        XCTAssertEqual(AmountParser.parse("8"), 8)
        XCTAssertEqual(AmountParser.parse("S/ 8.00"), 8)
        XCTAssertEqual(AmountParser.parse("S/. 8.00"), 8)
        XCTAssertEqual(AmountParser.parse("PEN 8.00"), 8)
        XCTAssertEqual(AmountParser.parse("8 PEN"), 8)
        XCTAssertEqual(AmountParser.parse("S/ 25,50"), 25.5)
        XCTAssertEqual(AmountParser.parse("1,200.50"), 1200.5)
        XCTAssertNil(AmountParser.parse("Tottus"))
    }

    func testElAvisoDeCompraDelBbvaSeLee() throws {
        let reader = try XCTUnwrap(AvisoReader.shared)
        let i = try XCTUnwrap(AvisoReader.item(
            from: "BBVA COMPRA ACEPTADA Tu compra fue realizada con éxito en TOTTUS EL AGUSTIN por 8 PEN con tarjeta de débito *1234",
            reader: reader, now: now, autoSave: (false, false)))
        XCTAssertEqual(i["amount"] as? Double, 8)
        XCTAssertEqual(i["peer"] as? String, "TOTTUS EL AGUSTIN")
        XCTAssertEqual(i["provider"] as? String, "tarjeta")
        XCTAssertEqual(AvisoReader.body(for: i), "S/ 8.00 · TOTTUS EL AGUSTIN · Tarjeta")
    }

    func testLaUbicacionDelPagoSeGuardaEnLosGastos() {
        var gasto: [String: Any] = ["type": "gasto"]
        PaymentPlace.add(latitude: -12.04, longitude: -76.99, accuracy: 12, street: "Av. Riva Agüero 100",
                         zone: "El Agustino", to: &gasto)
        XCTAssertEqual(gasto["latitude"] as? Double, -12.04)
        XCTAssertEqual(gasto["longitude"] as? Double, -76.99)
        XCTAssertEqual(gasto["accuracy"] as? Double, 12)
        XCTAssertEqual(gasto["place"] as? String, "Av. Riva Agüero 100, El Agustino")
    }

    func testUnIngresoNoGuardaUbicacion() {
        var ingreso: [String: Any] = ["type": "ingreso"]
        PaymentPlace.add(latitude: -12.04, longitude: -76.99, accuracy: 12, street: "", zone: nil, to: &ingreso)
        XCTAssertNil(ingreso["latitude"])
    }

    func testSinCoordenadasValidasNoSeGuardaNada() {
        var gasto: [String: Any] = ["type": "gasto"]
        PaymentPlace.add(latitude: 0, longitude: 0, accuracy: -1, street: "", zone: nil, to: &gasto)
        XCTAssertNil(gasto["latitude"])
        XCTAssertNil(gasto["place"])
    }
}
