import AppIntents
import CoreLocation
import Foundation

/// Acción de Atajos "Registrar movimiento".
///
/// Se usa desde la automatización "Transacción" de Wallet: cada vez que pagas con
/// Apple Pay en un POS, Atajos pasa el monto, el comercio y la tarjeta, y esta
/// acción los deja en la cola para que Flutter los guarde (ver `WalletPayment`).
@available(iOS 16.0, *)
struct RegistrarMovimientoIntent: AppIntent {
    static var title: LocalizedStringResource = "Registrar movimiento"
    static var description = IntentDescription(
        "Guarda un gasto en MiGasto con el monto, el comercio y la tarjeta que le pases.",
        categoryName: "Movimientos"
    )

    /// Se registra aunque la app esté cerrada: no abre MiGasto.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Monto", description: "Por ejemplo 25.50 o S/ 25.50")
    var monto: String

    @Parameter(title: "Comercio")
    var comercio: String

    @Parameter(title: "Tarjeta", description: "Nombre de la tarjeta de Wallet")
    var tarjeta: String?

    @Parameter(title: "Latitud", description: "Opcional, de la acción Obtener ubicación actual")
    var latitud: Double?

    @Parameter(title: "Longitud", description: "Opcional, de la acción Obtener ubicación actual")
    var longitud: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Registrar \(\.$monto) en \(\.$comercio) con \(\.$tarjeta)") {
            \.$latitud
            \.$longitud
        }
    }

    func perform() async throws -> some IntentResult {
        guard let amount = AmountParser.parse(monto), amount > 0 else {
            throw RegistroError.montoInvalido
        }
        let place = comercio.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = place.isEmpty ? "Desconocido" : place
        var item = WalletPayment.item(
            amount: amount,
            merchant: name,
            card: tarjeta,
            rawText: "Apple Pay: S/ \(String(format: "%.2f", amount)) en \(name)",
            now: Date()
        )
        if let lat = latitud, let lng = longitud {
            item["latitude"] = lat
            item["longitude"] = lng
        }
        SharedQueue.enqueue(item)
        await AvisoReader.notify(title: WalletPayment.title(for: item), body: WalletPayment.body(for: item))
        return .result()
    }
}

@available(iOS 16.0, *)
enum RegistroError: Error, CustomLocalizedStringResourceConvertible {
    case montoInvalido

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .montoInvalido: return "No pudimos leer el monto. Pásalo como 25.50."
        }
    }
}

/// Acción de Atajos "Registrar pago de Wallet": un solo campo, la «Entrada de atajo» de la
/// automatización de Wallet. Sirve cuando Atajos no deja elegir monto y comercio por separado:
/// MiGasto interpreta el texto y, si no logra leer el monto, deja el pago pendiente con el texto
/// original para que se complete a mano.
@available(iOS 16.0, *)
struct RegistrarPagoWalletIntent: AppIntent {
    static var title: LocalizedStringResource = "Registrar pago de Wallet"
    static var description = IntentDescription(
        "Guarda el pago que te pasa la automatización de Wallet. Solo pon la «Entrada de atajo».",
        categoryName: "Movimientos"
    )

    static var openAppWhenRun: Bool = false

    @Parameter(title: "Pago", description: "La «Entrada de atajo» de la automatización de Wallet")
    var pago: String

    /// Al pasar la «Entrada de atajo» como texto, Atajos entrega el comercio pero no el monto.
    @Parameter(title: "Monto", description: "Opcional: «Entrada de atajo» › Monto. Sin esto el pago queda en S/ 0 para completarlo a mano")
    var monto: String?

    @Parameter(title: "Ubicación", description: "Opcional: la acción «Obtener ubicación actual», para ver dónde pagaste en el mapa")
    var ubicacion: CLPlacemark?

    static var parameterSummary: some ParameterSummary {
        Summary("Registrar pago de Wallet \(\.$pago)") {
            \.$monto
            \.$ubicacion
        }
    }

    func perform() async throws -> some IntentResult {
        var parsed = WalletTextParser.parse(pago)
        if let monto, let amount = AmountParser.parse(monto), amount > 0 { parsed.amount = amount }
        let original = String(pago.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        var item = WalletPayment.item(
            amount: parsed.amount,
            merchant: parsed.merchant,
            card: parsed.card,
            rawText: "Apple Pay: \(original)",
            now: Date()
        )
        PaymentPlace.add(ubicacion, to: &item)
        SharedQueue.enqueue(item)
        await AvisoReader.notify(title: WalletPayment.title(for: item), body: WalletPayment.body(for: item))
        return .result()
    }
}

/// Dónde se pagó: la ubicación que Atajos toma en el momento del pago («Obtener ubicación
/// actual»). MiGasto solo tiene permiso de ubicación mientras se usa y al pagar está cerrada, así
/// que la toma Atajos, que tiene su propio permiso.
enum PaymentPlace {
    /// Solo en los gastos: un ingreso llega donde estés, no donde se hizo.
    static func add(_ placemark: CLPlacemark?, to item: inout [String: Any]) {
        guard let placemark, let location = placemark.location else { return }
        // Dirección legible, la que Atajos ya resolvió (calle y zona).
        let street = [placemark.thoroughfare, placemark.subThoroughfare]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        add(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            accuracy: location.horizontalAccuracy, street: street,
            zone: placemark.subLocality ?? placemark.locality, to: &item)
    }

    static func add(latitude: Double, longitude: Double, accuracy: Double, street: String, zone: String?,
                    to item: inout [String: Any]) {
        guard item["type"] as? String != "ingreso",
              CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)),
              latitude != 0 || longitude != 0 else { return }
        item["latitude"] = latitude
        item["longitude"] = longitude
        if accuracy >= 0 { item["accuracy"] = accuracy }
        let place = [street, zone ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        if !place.isEmpty { item["place"] = place }
    }
}

/// Convierte un pago con Apple Pay en un gasto para la cola que vacía Flutter.
///
/// Como los avisos de correo, SMS y constancias, queda «Por confirmar» salvo que el usuario
/// active «Guardar gastos solos» en Ajustes. Si no se pudo leer el monto, espera siempre: así
/// no se pierde y se completa a mano.
enum WalletPayment {
    static func item(
        amount: Double?,
        merchant: String?,
        card: String?,
        rawText: String,
        now: Date,
        autoSaveExpense: Bool = AvisoReader.autoSaveSettings().expense
    ) -> [String: Any] {
        let known = (amount ?? 0) > 0
        let name = merchant?.trimmingCharacters(in: .whitespacesAndNewlines)
        var item: [String: Any] = [
            "amount": known ? amount! : 0.0,
            "peer": (name?.isEmpty ?? true) ? "Pago con Apple Pay" : name!,
            "provider": "tarjeta",
            "type": "gasto",
            "channel": "wallet",
            "rawText": rawText,
            "confirmed": known && autoSaveExpense,
            "at": Int(now.timeIntervalSince1970 * 1000),
        ]
        if let card = card?.trimmingCharacters(in: .whitespacesAndNewlines), !card.isEmpty {
            item["card"] = card
        }
        return item
    }

    static func title(for item: [String: Any]) -> String {
        if (item["amount"] as? Double ?? 0) <= 0 { return "Pago con Apple Pay por completar" }
        return item["confirmed"] as? Bool == true ? "Gasto guardado" : "Gasto por confirmar"
    }

    /// «S/ 25.50 · Tambo · Visa BBVA ···4821».
    static func body(for item: [String: Any]) -> String {
        let amount = item["amount"] as? Double ?? 0
        // Casi siempre es el atajo: falta poner «Entrada de atajo › Monto» en el campo Monto.
        if amount <= 0 {
            return "Llegó sin monto: complétalo en MiGasto. En el atajo, pon «Entrada de atajo › Monto» en el campo Monto."
        }
        return [String(format: "S/ %.2f", amount), item["peer"] as? String ?? "", item["card"] as? String ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Interpreta el texto que entrega Wallet cuando Atajos no separa los datos.
enum WalletTextParser {
    struct Result {
        var amount: Double?
        var merchant: String?
        var card: String?
    }

    static func parse(_ raw: String) -> Result {
        var result = Result()
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return result }

        // Campos con etiqueta: «Comercio: Tambo», «Merchant: Tambo», «Tarjeta: Visa ···4821».
        func labeled(_ names: [String]) -> String? {
            for name in names {
                let pattern = "(?im)^\\s*\(name)\\s*[:=]\\s*(.+)$"
                if let re = try? NSRegularExpression(pattern: pattern),
                   let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   let r = Range(m.range(at: 1), in: text) {
                    let value = String(text[r]).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return value }
                }
            }
            return nil
        }

        result.merchant = labeled(["Comercio", "Merchant", "Nombre", "Name"])
        result.card = labeled(["Tarjeta o pase", "Tarjeta", "Card or Pass", "Card"])
        if let a = labeled(["Monto", "Cantidad", "Importe", "Amount"]) {
            result.amount = AmountParser.parse(a)
        }

        // Monto suelto: junto a una moneda («S/ 25.50», «PEN 25.50», «$25.50») o el primer número con decimales.
        if result.amount == nil {
            let patterns = [
                "(?:S/\\.?|PEN|USD|US\\$|\\$)\\s*([0-9][0-9.,]*)",
                "([0-9][0-9.,]*)\\s*(?:soles|PEN|USD)",
                "([0-9]+[.,][0-9]{2})(?![0-9])",
            ]
            for pattern in patterns {
                if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                   let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   let r = Range(m.range(at: 1), in: text),
                   let value = AmountParser.parse(String(text[r])) {
                    result.amount = value
                    break
                }
            }
        }

        // Sin etiqueta: la primera línea que no es un monto ni una tarjeta es el comercio.
        if result.merchant == nil {
            let lines = text.components(separatedBy: CharacterSet(charactersIn: "\n·|"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            result.merchant = lines.first { line in
                let digits = line.filter { $0.isNumber }.count
                return digits * 2 < line.count && !line.contains("···") && !line.lowercased().contains("visa")
                    && !line.lowercased().contains("mastercard")
            }
        }
        return result
    }
}

/// Lee montos como "25.50", "S/ 25,50", "S/. 8.00", "8 PEN" o "1,200.50": el primer número.
enum AmountParser {
    static func parse(_ raw: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: "\\d{1,3}(?:,\\d{3})+(?:\\.\\d+)?|\\d+(?:[.,]\\d+)?"),
              let m = re.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let r = Range(m.range, in: raw) else { return nil }
        var s = String(raw[r])
        if s.range(of: "^\\d{1,3}(,\\d{3})+(\\.\\d+)?$", options: .regularExpression) != nil {
            s = s.replacingOccurrences(of: ",", with: "")
        } else {
            s = s.replacingOccurrences(of: ",", with: ".")
        }
        return Double(s)
    }
}

/// Hace que la acción aparezca en Atajos y en Spotlight.
@available(iOS 16.4, *)
struct MiGastoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RegistrarMovimientoIntent(),
            phrases: ["Registrar un movimiento en \(.applicationName)"],
            shortTitle: "Registrar movimiento",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: RegistrarPagoWalletIntent(),
            phrases: ["Registrar un pago de Wallet en \(.applicationName)"],
            shortTitle: "Registrar pago de Wallet",
            systemImageName: "creditcard"
        )
        AppShortcut(
            intent: RegistrarAvisoIntent(),
            phrases: ["Registrar un aviso de pago en \(.applicationName)"],
            shortTitle: "Registrar aviso de pago",
            systemImageName: "text.viewfinder"
        )
    }
}
