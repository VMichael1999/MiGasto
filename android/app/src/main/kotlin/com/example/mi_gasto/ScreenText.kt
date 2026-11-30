package com.example.mi_gasto

/**
 * El texto de un elemento de la pantalla tal como lo lee el lector de pagos.
 *
 * Desde noviembre de 2026 la constancia de Yape dibuja el «S/» como imagen: el texto del monto es
 * solo «0.10» y la moneda está en la descripción de accesibilidad («0.10 soles»). Sin el «S/» el
 * lector no lo reconoce como monto, así que se le pone delante.
 */
object ScreenText {
    private val amountWithCurrency = Regex(
        "^\\s*(\\d{1,3}(?:,\\d{3})+(?:\\.\\d{1,2})?|\\d+(?:[.,]\\d{1,2})?)\\s+(soles|sol|d[oó]lares|d[oó]lar)\\s*$",
        RegexOption.IGNORE_CASE,
    )

    /**
     * Agrega [piece] al texto de la pantalla. Si Yape dibujó el «S/» como texto aparte y el monto
     * ya lo trae (por la descripción), no se repite: «S/ S/ 0.20» dejaba «S/» como el nombre.
     */
    fun append(out: StringBuilder, piece: String) {
        val p = if (out.trimEnd().endsWith("S/") && piece.startsWith("S/ ")) piece.removePrefix("S/ ") else piece
        if (out.isNotEmpty()) out.append(' ')
        out.append(p)
    }

    fun of(text: String?, description: String?): String? {
        val t = text?.trim()
        if (t.isNullOrEmpty()) return null
        val d = description?.trim() ?: return t
        val m = amountWithCurrency.find(d) ?: return t
        // Solo si el texto es el mismo número: la descripción no reemplaza un texto distinto.
        if (t.replace(" ", "") != m.groupValues[1].replace(" ", "")) return t
        val dollars = m.groupValues[2].lowercase().startsWith("d")
        return (if (dollars) "US$ " else "S/ ") + t
    }
}
