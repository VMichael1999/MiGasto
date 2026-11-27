import XCTest
@testable import Runner

/// Capturas compartidas a MiGasto («Guardar en MiGasto»): el texto llega con su lugar en la
/// pantalla, como lo da Vision. Las posiciones copian las de una constancia real del BBVA; los
/// nombres y números son inventados.
final class ReceiptReaderTests: XCTestCase {
    private var reader: PaymentReader!

    override func setUpWithError() throws {
        reader = try XCTUnwrap(AvisoReader.shared, "reader_rules.json debe estar en la app")
    }

    private func box(_ text: String, x: Double, to maxX: Double, y: Double, h: Double = 0.02) -> TextBox {
        TextBox(text: text, minX: x, maxX: maxX, midY: y, height: h)
    }

    /// «Envío a contactos» del BBVA (Plin) a una billetera, en el orden en que Vision lo entrega:
    /// en algunas filas el valor llega antes que la etiqueta.
    private var bbva: [TextBox] {
        [
            box("Envíoa contactos", x: 0.33, to: 0.67, y: 0.965, h: 0.015),
            box("Operación", x: 0.25, to: 0.81, y: 0.752, h: 0.042),
            box("exitosa", x: 0.34, to: 0.72, y: 0.706, h: 0.034),
            box("24 noviembre 2026,21:56", x: 0.23, to: 0.77, y: 0.653, h: 0.023),
            box("Importe enviado", x: 0.34, to: 0.66, y: 0.611, h: 0.019),
            box("S/ 1.00", x: 0.31, to: 0.69, y: 0.566, h: 0.041),
            box("Dale", x: 0.82, to: 0.92, y: 0.457),
            box("Entidad de destino", x: 0.07, to: 0.45, y: 0.456),
            box("S/ 0.00", x: 0.76, to: 0.91, y: 0.408),
            box("Comisión", x: 0.07, to: 0.28, y: 0.406),
            box("0000012300000", x: 0.56, to: 0.91, y: 0.358),
            box("Número de operación", x: 0.08, to: 0.51, y: 0.356),
            box("0000", x: 0.79, to: 0.91, y: 0.336),
            box("Envío a contactos", x: 0.57, to: 0.91, y: 0.289),
            box("Tipo de operación", x: 0.08, to: 0.44, y: 0.286),
            box("Ana lucía pérez", x: 0.52, to: 0.91, y: 0.238),
            box("Contacto", x: 0.09, to: 0.27, y: 0.238),
            box("ríos • 0123", x: 0.68, to: 0.92, y: 0.218),
            box("Cuenta ganadora", x: 0.58, to: 0.91, y: 0.170),
            box("Cuenta de origen", x: 0.09, to: 0.42, y: 0.169),
            box("001100000000000000", x: 0.46, to: 0.91, y: 0.150),
            box("43", x: 0.85, to: 0.91, y: 0.128),
        ]
    }

    func testLasFilasDeLaTablaSeRearmanDeIzquierdaADerecha() {
        let lines = ReceiptLayout.lines(ReceiptLayout.rows(bbva))
        XCTAssertTrue(lines.contains("Entidad de destino Dale"))
        XCTAssertTrue(lines.contains("Contacto Ana lucía pérez"))
        XCTAssertEqual(lines.first, "Envíoa contactos")
    }

    func testElValorPartidoEnDosFilasSeJunta() {
        let fields = ReceiptLayout.fields(ReceiptLayout.rows(bbva))
        XCTAssertEqual(fields.first { $0.label == "Contacto" }?.value, "Ana lucía pérez ríos • 0123")
        XCTAssertEqual(fields.first { $0.label == "Cuenta de origen" }?.value, "Cuenta ganadora 001100000000000000 43")
    }

    func testEnvioAContactosDelBbvaEsUnPlinEnviado() throws {
        let p = try XCTUnwrap(reader.parse(receipt: bbva))
        XCTAssertEqual(p.amount, 1)
        XCTAssertEqual(p.provider, "plin")
        XCTAssertFalse(p.isIncome)
        XCTAssertEqual(p.currency, "PEN")
        // El nombre sale de «Contacto», sin los últimos dígitos de la cuenta; «Dale» es la
        // billetera de destino, no la persona.
        XCTAssertEqual(p.peer, "Ana lucía pérez ríos")
    }

    func testUnaConstanciaQueNoDiceLaAppIgualTraeElMonto() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("Transferencia exitosa", x: 0.2, to: 0.8, y: 0.8),
            box("S/ 25.50", x: 0.3, to: 0.7, y: 0.7, h: 0.04),
            box("Destinatario:", x: 0.08, to: 0.35, y: 0.5),
            box("Juan Torres", x: 0.6, to: 0.92, y: 0.5),
        ]))
        XCTAssertEqual(p.amount, 25.5)
        XCTAssertEqual(p.provider, "otro")
        XCTAssertFalse(p.isIncome)
        XCTAssertEqual(p.peer, "Juan Torres")
    }

    func testUnaConstanciaDeIngresoSinAppEsIngreso() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("Recibiste S/ 40.00", x: 0.2, to: 0.8, y: 0.8),
            box("Remitente", x: 0.08, to: 0.3, y: 0.5),
            box("Rosa Díaz", x: 0.6, to: 0.92, y: 0.5),
        ]))
        XCTAssertEqual(p.provider, "otro")
        XCTAssertTrue(p.isIncome)
        XCTAssertEqual(p.peer, "Rosa Díaz")
    }

    func testLaConstanciaDeYapeSeLeeComoAntes() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("¡Yapeaste!", x: 0.3, to: 0.7, y: 0.85),
            box("S/ 12", x: 0.35, to: 0.65, y: 0.75, h: 0.05),
            box("Juan Pérez", x: 0.3, to: 0.7, y: 0.68),
            box("01 oct. 2026 09:48 a. m.", x: 0.25, to: 0.75, y: 0.64),
            box("DATOS DE LA TRANSACCIÓN", x: 0.1, to: 0.6, y: 0.5),
        ]))
        XCTAssertEqual(p.provider, "yape")
        XCTAssertEqual(p.peer, "Juan Pérez")
        XCTAssertEqual(p.amount, 12)
    }

    /// Constancia de Yape desde noviembre de 2026, con las posiciones que da Vision en una captura
    /// real; el nombre es inventado. Vision lee el «S/» pequeño como «SI».
    func testYapeoAUnPlinConElSimboloLeidoComoSI() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("5:39", x: 0.135, to: 0.233, y: 0.965, h: 0.018),
            box("yape", x: 0.145, to: 0.274, y: 0.821, h: 0.044),
            box("¡Yapeaste!", x: 0.078, to: 0.340, y: 0.692, h: 0.026),
            box("Compartir", x: 0.660, to: 0.912, y: 0.693, h: 0.021),
            box("SI 30", x: 0.074, to: 0.322, y: 0.631, h: 0.047),
            box("Ana Lucía Pérez Ríos", x: 0.094, to: 0.700, y: 0.577, h: 0.023),
            box("• 27 nov. 2026 | • 5:30 p.m.", x: 0.085, to: 0.629, y: 0.543, h: 0.019),
            box("DATOS DE LA TRANSACCIÓN", x: 0.079, to: 0.491, y: 0.485, h: 0.016),
            box("Nro. de celular", x: 0.082, to: 0.352, y: 0.443, h: 0.018),
            box("Destino", x: 0.082, to: 0.223, y: 0.411, h: 0.016),
            box("Nro. de operación", x: 0.081, to: 0.412, y: 0.375, h: 0.020),
            box("*** *** 123", x: 0.707, to: 0.916, y: 0.446, h: 0.016),
            box("Plin", x: 0.846, to: 0.915, y: 0.411, h: 0.016),
            box("1234567", x: 0.739, to: 0.918, y: 0.377, h: 0.016),
            box("Nuevo Yapeo", x: 0.405, to: 0.655, y: 0.289, h: 0.021),
        ]))
        XCTAssertEqual(p.amount, 30)
        XCTAssertEqual(p.provider, "yape")
        XCTAssertFalse(p.isIncome)
        XCTAssertEqual(p.peer, "Ana Lucía Pérez Ríos")
    }

    func testYapeoDeUnServicioTomaElServicioYNoAlTitular() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("¡Yapeaste el servicio!", x: 0.075, to: 0.592, y: 0.703, h: 0.028),
            box("Compartir", x: 0.660, to: 0.912, y: 0.703, h: 0.021),
            box("SI 569", x: 0.074, to: 0.398, y: 0.642, h: 0.048),
            box("Vana", x: 0.082, to: 0.195, y: 0.589, h: 0.019),
            box("• 27 nov. 2026 | © 5:27 p.m.", x: 0.085, to: 0.626, y: 0.554, h: 0.022),
            box("DATOS DE LA TRANSACCIÓN", x: 0.079, to: 0.491, y: 0.496, h: 0.015),
            box("Servicio", x: 0.081, to: 0.230, y: 0.456, h: 0.017),
            box("Código de cliente", x: 0.081, to: 0.403, y: 0.420, h: 0.021),
            box("Titular", x: 0.082, to: 0.201, y: 0.387, h: 0.016),
            box("Nro. de operación", x: 0.081, to: 0.415, y: 0.353, h: 0.022),
            box("Código de Pago", x: 0.616, to: 0.916, y: 0.454, h: 0.022),
            box("A123456", x: 0.739, to: 0.918, y: 0.422, h: 0.016),
            box("Ana Lucía Pérez Ríos", x: 0.289, to: 0.915, y: 0.387, h: 0.018),
            box("00012345", x: 0.717, to: 0.918, y: 0.355, h: 0.018),
        ]))
        XCTAssertEqual(p.amount, 569)
        XCTAssertEqual(p.provider, "yape")
        XCTAssertFalse(p.isIncome)
        XCTAssertEqual(p.peer, "Vana")
    }

    /// La imagen que arma el botón «Compartir» de Yape, con las posiciones que da Vision: el «S/»
    /// sale «$/» y el dibujo del billete trae texto encima del monto. El titular es inventado.
    func testLaImagenQueComparteYapeConElBillete() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("yape", x: 0.135, to: 0.273, y: 0.832, h: 0.073),
            box("SANTA", x: 0.720, to: 0.882, y: 0.881, h: 0.035),
            box("ROSA", x: 0.720, to: 0.864, y: 0.846, h: 0.036),
            box("DE LIMA", x: 0.720, to: 0.868, y: 0.813, h: 0.028),
            box("¡Yapeaste el servicio!", x: 0.067, to: 0.556, y: 0.629, h: 0.042),
            box("$/ 569", x: 0.071, to: 0.372, y: 0.541, h: 0.070),
            box("Vana", x: 0.074, to: 0.184, y: 0.459, h: 0.034),
            box("• 27 nov. 2026 | O 5:27 p.m.", x: 0.080, to: 0.586, y: 0.408, h: 0.026),
            box("DATOS DE LA TRANSACCIÓN", x: 0.077, to: 0.462, y: 0.317, h: 0.026),
            box("Servicio", x: 0.078, to: 0.216, y: 0.259, h: 0.022),
            box("Código de Pago", x: 0.644, to: 0.925, y: 0.257, h: 0.031),
            box("Código de cliente", x: 0.078, to: 0.379, y: 0.206, h: 0.028),
            box("A123456", x: 0.753, to: 0.924, y: 0.207, h: 0.025),
            box("Titular", x: 0.075, to: 0.189, y: 0.155, h: 0.024),
            box("Ana Lucía Pérez Ríos", x: 0.338, to: 0.922, y: 0.153, h: 0.028),
            box("Nro. de operación", x: 0.078, to: 0.384, y: 0.102, h: 0.028),
            box("00012345", x: 0.736, to: 0.922, y: 0.103, h: 0.023),
        ]))
        XCTAssertEqual(p.amount, 569)
        XCTAssertEqual(p.provider, "yape")
        XCTAssertFalse(p.isIncome)
        XCTAssertEqual(p.peer, "Vana")
    }

    /// Captura de pantalla con la hora del teléfono y el billete «MIGUEL GRAU» encima del monto.
    func testLaCapturaConElBilleteTomaElNombreDeDebajoDelMonto() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("5:39", x: 0.135, to: 0.233, y: 0.965, h: 0.018),
            box("MIGUEL", x: 0.730, to: 0.918, y: 0.844, h: 0.023),
            box("yape", x: 0.145, to: 0.274, y: 0.821, h: 0.044),
            box("GRAU", x: 0.729, to: 0.877, y: 0.822, h: 0.019),
            box("¡Yapeaste!", x: 0.078, to: 0.340, y: 0.692, h: 0.026),
            box("Compartir", x: 0.660, to: 0.912, y: 0.693, h: 0.021),
            box("S/ 30", x: 0.074, to: 0.322, y: 0.631, h: 0.047),
            box("Ana Lucía Pérez Ríos", x: 0.094, to: 0.700, y: 0.577, h: 0.023),
            box("• 27 nov. 2026 | • 5:30 p.m.", x: 0.085, to: 0.629, y: 0.543, h: 0.019),
            box("DATOS DE LA TRANSACCIÓN", x: 0.079, to: 0.491, y: 0.485, h: 0.016),
        ]))
        XCTAssertEqual(p.amount, 30)
        XCTAssertEqual(p.peer, "Ana Lucía Pérez Ríos")
    }

    func testDebajoDelMontoUnaFechaNoEsElNombre() throws {
        let p = try XCTUnwrap(reader.parse(receipt: [
            box("Transferencia exitosa", x: 0.2, to: 0.8, y: 0.8),
            box("S/ 25.50", x: 0.3, to: 0.7, y: 0.7, h: 0.04),
            box("24 noviembre 2026,21:56", x: 0.2, to: 0.8, y: 0.62),
        ]))
        XCTAssertEqual(p.amount, 25.5)
        XCTAssertEqual(p.peer, "Desconocido")
    }

    func testElSimboloDelSolMalLeidoSoloSeCorrigeAntesDeUnaCifra() {
        func fixed(_ t: String) -> String { ReceiptLayout.withSolesSymbol(box(t, x: 0, to: 1, y: 0.5)).text }
        XCTAssertEqual(fixed("SI 30"), "S/ 30")
        XCTAssertEqual(fixed("S|569"), "S/569")
        XCTAssertEqual(fixed("$/ 569"), "S/ 569")
        XCTAssertEqual(fixed("$ 20.00"), "$ 20.00")
        XCTAssertEqual(fixed("SI"), "S/")
        XCTAssertEqual(fixed("S/ 12.50"), "S/ 12.50")
        XCTAssertEqual(fixed("SIN COMISIÓN"), "SIN COMISIÓN")
        XCTAssertEqual(fixed("Servicio"), "Servicio")
    }

    func testSinMontoOConUnaCompraRechazadaNoHayPago() {
        XCTAssertNil(reader.parse(receipt: [box("Operación exitosa", x: 0.2, to: 0.8, y: 0.8)]))
        XCTAssertNil(reader.parse(receipt: [box("Compra rechazada por S/ 30.00", x: 0.1, to: 0.9, y: 0.8)]))
        XCTAssertNil(reader.parse(receipt: []))
    }
}
