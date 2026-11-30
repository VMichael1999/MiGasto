package com.example.mi_gasto

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class ParseResult(
    val amount: Double,
    val peer: String,
    val provider: String,
    /** "gasto" o "ingreso" */
    val type: String,
    /** "PEN" (soles) o "USD" (dólares); [amount] está en esta moneda. */
    val currency: String = "PEN",
)

/**
 * Lector de pagos y clasificador de categorías.
 *
 * Lee los mismos archivos que Dart (`assets/reader_rules.json` y
 * `assets/category_rules.json`), que Flutter empaqueta en `flutter_assets`,
 * para que ambos lados reconozcan lo mismo.
 */
class ReaderRules private constructor(
    private val rules: JSONObject,
    private val categories: JSONObject,
) {
    private val options = setOf(RegexOption.IGNORE_CASE)
    private val amountRegex = Regex(rules.getString("amount"), options)
    /** Monto en dólares: solo si el texto no trae uno en soles. */
    private val usdAmountRegex = rules.optString("usdAmount").takeIf { it.isNotEmpty() }?.let { Regex(it, options) }
    private val incomeRegexes = compileAll(rules.getJSONArray("income"))
    private val expenseRegexes = compileAll(rules.getJSONArray("expense"))
    /** Avisos con monto que no son un pago hecho: compra rechazada, código para confirmar, recordatorio. */
    private val ignoreRegexes = rules.optJSONArray("ignore")?.let(::compileAll) ?: emptyList()
    private val prepositions = strings(rules.getJSONArray("peerPrepositions")).joinToString("|")
    private val cleanPhrases = strings(rules.getJSONArray("cleanPhrases")).sortedByDescending { it.length }
    private val stopWords = strings(rules.getJSONArray("peerStopWords"))
    private val unknownPeer = rules.getString("unknownPeer")
    private val titlePrefixRegex = rules.optJSONArray("titlePrefixes")?.let(::strings)
        ?.takeIf { it.isNotEmpty() }
        ?.let { names -> Regex("^(?:(?:" + names.joinToString("|") { Regex.escape(it) } + ")(?![\\p{L}\\p{N}])\\s*)+", options) }

    private val gastoGroups = categoryGroups(categories.getJSONArray("gasto"))
    private val ingresoGroups = categoryGroups(categories.getJSONArray("ingreso"))

    private fun compileAll(array: JSONArray): List<Regex> =
        strings(array).map { Regex(it, options) }

    private fun strings(array: JSONArray): List<String> =
        (0 until array.length()).map { array.getString(it) }

    private fun keywordRegex(keyword: String) =
        Regex("(?<![\\p{L}\\p{N}])" + Regex.escape(keyword) + "(?![\\p{L}\\p{N}])", options)

    private fun categoryGroups(array: JSONArray): List<Pair<String, List<Regex>>> =
        (0 until array.length()).map { i ->
            val group = array.getJSONObject(i)
            group.getString("category") to strings(group.getJSONArray("keywords")).map(::keywordRegex)
        }

    private val operationIdRegex = rules.optString("operationId").takeIf { it.isNotEmpty() }
        ?.let { Regex(it, RegexOption.IGNORE_CASE) }

    /** Número de operación de una constancia (identifica el pago aunque la pantalla se lea otra vez). */
    fun operationId(text: String): String? = operationIdRegex?.find(text)?.groupValues?.get(1)

    private val detailPatterns = ReceiptDetails.Patterns(
        destination = rules.optString("destination"),
        phone = rules.optString("maskedPhone"),
        operation = rules.optString("operationId"),
    )

    /** Destino, celular oculto, operación y fecha de una constancia, para la ventana y el aviso. */
    fun details(text: String): ReceiptDetails = ReceiptDetails.read(text, detailPatterns)

    private val screenReceiptRegex = rules.optString("screenReceipt").takeIf { it.isNotEmpty() }
        ?.let { Regex(it, RegexOption.IGNORE_CASE) }

    /**
     * Si el texto de una pantalla es una constancia de pago. Las demás pantallas de la app
     * (inicio con el saldo, movimientos, etc.) no son pagos nuevos aunque traigan montos.
     */
    fun isScreenReceipt(text: String): Boolean = screenReceiptRegex?.containsMatchIn(text) == true

    private val operationStampRegex = rules.optString("operationStamp").takeIf { it.isNotEmpty() }
        ?.let { Regex(it, RegexOption.IGNORE_CASE) }

    /**
     * Fecha y hora impresas en una constancia ("01 oct. 2026 12:36 p. m."). Sirve para reconocer la
     * misma constancia cuando el número de operación no se alcanza a ver en pantalla.
     */
    fun operationStamp(text: String): String? =
        operationStampRegex?.find(text)?.value?.lowercase()?.replace(Regex("[\\s.|]+"), "")

    /** Paquetes de las apps cuyas notificaciones se leen. */
    val apps: Set<String> = strings(rules.getJSONArray("apps")).toSet()

    /**
     * `null` si el texto no es un pago reconocible. [app] es el paquete que publicó la
     * notificación: da la fuente cuando el texto no la nombra (un yape con código de
     * seguridad no dice «Yape» y Google Wallet nunca lo dice).
     */
    fun parse(text: String, app: String? = null): ParseResult? {
        if (ignoreRegexes.any { it.containsMatchIn(text) }) return null
        val provider = provider(text) ?: providerByApp(app) ?: return null
        val solesMatch = amountRegex.find(text)
        val match = solesMatch ?: usdAmountRegex?.find(text) ?: return null
        val currency = if (solesMatch != null) "PEN" else "USD"
        val amount = parseAmount(match.groupValues[1]) ?: return null
        if (amount <= 0.0) return null

        val isIncome = direction(text, provider) ?: return null
        val peer = peer(text, match, isIncome)
        return ParseResult(
            amount = amount,
            peer = if (peer.isEmpty()) unknownPeer else peer,
            provider = provider,
            type = if (isIncome) "ingreso" else "gasto",
            currency = currency,
        )
    }

    private fun provider(text: String): String? {
        val lower = text.lowercase()
        val providers = rules.getJSONArray("providers")
        for (i in 0 until providers.length()) {
            val p = providers.getJSONObject(i)
            val boundary = p.optBoolean("wordBoundary", false)
            for (k in strings(p.getJSONArray("keywords"))) {
                val found = if (boundary) keywordRegex(k).containsMatchIn(lower) else lower.contains(k)
                if (found) return p.getString("id")
            }
        }
        return null
    }

    private fun providerByApp(app: String?): String? =
        app?.let { rules.optJSONObject("providerByApp")?.optString(it) }?.takeIf { it.isNotEmpty() }

    /** true ingreso, false gasto, null si no se puede saber. */
    private fun direction(text: String, provider: String): Boolean? {
        // Primero los ingresos: "te yapeó" contiene la raíz de "yapeaste".
        if (incomeRegexes.any { it.containsMatchIn(text) }) return true
        if (expenseRegexes.any { it.containsMatchIn(text) }) return false
        return when (rules.getJSONObject("defaultTypeByProvider").optString(provider)) {
            "gasto" -> false
            "ingreso" -> true
            else -> null
        }
    }

    private fun parseAmount(raw: String): Double? {
        var s = raw.trim()
        s = if (Regex("^\\d{1,3}(,\\d{3})+(\\.\\d+)?$").matches(s)) s.replace(",", "") else s.replace(",", ".")
        return s.toDoubleOrNull()
    }

    private fun peer(text: String, amount: MatchResult, isIncome: Boolean): String {
        val after = text.substring(amount.range.last + 1).trim()
        val before = withoutTitlePrefix(text.substring(0, amount.range.first).trim())

        fun fromAfter(): String {
            val m = Regex("^($prepositions)\\b(.*)", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                .find(after) ?: return ""
            // Lo que sigue a «con» es la tarjeta, no el comercio: «PEN35.00 con Visa Clasica …»
            // (Google Wallet). Si después viene «en», ahí está el comercio: «S/ 25.78 con tu
            // Tarjeta de Débito BCP en WL *STEAM PURCHASE.» (correo del BCP).
            if (m.groupValues[1].equals("con", ignoreCase = true)) {
                val place = Regex("\\sen\\s+(.+)$", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                    .find(m.groupValues[2]) ?: return ""
                return clean(place.groupValues[1])
            }
            return clean(m.groupValues[2])
        }

        // En ingresos el nombre suele ir antes; en gastos, después.
        val first = if (isIncome) clean(before) else fromAfter()
        if (first.isNotEmpty()) return first
        if (isIncome) nameBeforeIncomeVerb(after).takeIf { it.isNotEmpty() }?.let { return it }
        val second = if (isIncome) fromAfter() else clean(before)
        if (second.isNotEmpty() || isIncome) return second
        return fromAfterWithoutPreposition(after)
    }

    /** Quita el título que es solo el nombre del banco («Interbank Ana te ha plineado»). */
    private fun withoutTitlePrefix(before: String): String =
        titlePrefixRegex?.replaceFirst(before, "")?.trim() ?: before

    /**
     * Ingreso con el monto en el título y el nombre después: «Recibiste S/ 1.5 🙌 ANA PÉREZ
     * te envió dinero.» (Lemon). Se toma lo que hay entre el monto y el verbo («te envió»).
     */
    private fun nameBeforeIncomeVerb(after: String): String {
        val cut = incomeRegexes.mapNotNull { it.find(after)?.range?.first }.minOrNull() ?: return ""
        val name = clean(after.substring(0, cut))
        return if (name.length in 2..60) name else ""
    }

    /**
     * Constancia de Yape al enviar: el nombre va justo después del monto, sin "a" ni "de"
     * ("¡Yapeaste! S/ 1 Juan Pérez 01 oct. 2026 09:48 a. m. DATOS DE LA TRANSACCIÓN ...").
     * Se toma hasta la primera cifra (la fecha) y se descarta si queda demasiado largo.
     */
    private fun fromAfterWithoutPreposition(after: String): String {
        // «… S/ 2.00 desde tu Clasica Soles»: lo que sigue es tu cuenta, no a quién pagaste.
        if (after.lowercase().startsWith("desde ")) return ""
        val cut = Regex("\\d").find(after)?.range?.first ?: after.length
        val name = clean(after.substring(0, cut))
        return if (name.length in 2..60) name else ""
    }

    private fun clean(input: String): String {
        var t = input
        for (stop in stopWords) {
            val i = t.lowercase().indexOf(stop)
            if (i > 0) t = t.substring(0, i)
        }
        for (phrase in cleanPhrases) {
            t = t.replace(
                Regex("(^|[^\\p{L}])" + Regex.escape(phrase) + "(?![\\p{L}])", options),
                " ",
            )
        }
        // «a Ana» pierde la «a», pero «A. R. C. N.» (iniciales de Interbank) no.
        t = t.replace(Regex("^\\s*($prepositions)\\b(?!\\.)", options), "")
        t = t.replace(Regex("\\b($prepositions)\\s*$", options), "")
        // Emojis de los títulos («¡Recibiste un Plin! 💸»).
        t = t.replace(Regex("\\p{So}"), " ")
        t = t.replace(Regex("\\s+"), " ")
        t = t.replace(Regex("^[\\s:,\\-¡!.*_•·|]+|[\\s:,\\-¡!.*_•·|]+$"), "")
        // Sin ninguna letra no es un nombre («****534», la cuenta de destino de Interbank).
        return if (Regex("\\p{L}").containsMatchIn(t)) t else ""
    }

    /**
     * Categoría sugerida (nombre del enum de Dart). Para gastos se respeta lo que
     * el usuario aprendió en la app (`overrides`: comercio en minúsculas -> categoría).
     */
    fun classify(text: String, peer: String, type: String, overrides: Map<String, String>): String {
        val combined = "$text $peer"
        if (type == "ingreso") {
            return firstMatch(ingresoGroups, combined) ?: categories.getString("ingresoDefault")
        }
        overrides[peer.lowercase().trim()]?.let { learned ->
            if (learned !in INCOME_CATEGORIES) return learned
        }
        return firstMatch(gastoGroups, combined) ?: categories.getString("gastoDefault")
    }

    private fun firstMatch(groups: List<Pair<String, List<Regex>>>, text: String): String? =
        groups.firstOrNull { (_, patterns) -> patterns.any { it.containsMatchIn(text) } }?.first

    companion object {
        private val INCOME_CATEGORIES = setOf("sueldo", "transferenciaRecibida", "venta", "otrosIngresos")

        @Volatile
        private var cached: ReaderRules? = null

        private fun read(context: Context, name: String): JSONObject =
            JSONObject(
                context.assets.open("flutter_assets/assets/$name").bufferedReader(Charsets.UTF_8).use { it.readText() }
            )

        /** Carga las reglas una sola vez. `null` si los archivos no están. */
        fun get(context: Context): ReaderRules? {
            cached?.let { return it }
            return try {
                val loaded = ReaderRules(read(context, "reader_rules.json"), read(context, "category_rules.json"))
                cached = loaded
                loaded
            } catch (e: Exception) {
                android.util.Log.e("ReaderRules", "No se pudieron cargar las reglas del lector", e)
                null
            }
        }

        /** Nombre visible de una categoría. */
        fun categoryLabel(name: String): String = when (name) {
            "alimentacion" -> "Alimentación"
            "transporte" -> "Transporte"
            "compras" -> "Compras"
            "servicios" -> "Servicios"
            "entretenimiento" -> "Entretenimiento"
            "sueldo" -> "Sueldo"
            "transferenciaRecibida" -> "Transferencia recibida"
            "venta" -> "Venta"
            else -> "Otros"
        }
    }
}
