package com.example.mi_gasto

import android.content.Context
import android.net.Uri
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.json.JSONArray
import org.json.JSONObject

/**
 * «Compartir» una captura a MiGasto: se lee el texto en el teléfono (ML Kit, sin internet) y se
 * pasa a Flutter cada línea con su lugar en la imagen, en fracciones y con la y desde abajo, como
 * la da el lector del iPhone: así Flutter rearma la tabla de la constancia con la misma lógica.
 * La imagen no se guarda.
 */
object ShareCapture {
    private const val TAG = "ShareCapture"

    /** Una línea leída: texto y caja en píxeles (desde arriba a la izquierda). */
    data class Line(val text: String, val left: Int, val top: Int, val right: Int, val bottom: Int)

    /** Una línea en fracciones de la imagen, con la y desde abajo. */
    data class Box(val text: String, val minX: Double, val maxX: Double, val midY: Double, val height: Double)

    fun normalize(lines: List<Line>, width: Int, height: Int): List<Box> {
        if (width <= 0 || height <= 0) return emptyList()
        val w = width.toDouble()
        val h = height.toDouble()
        return lines.filter { it.text.isNotBlank() }.map {
            Box(
                text = it.text.trim(),
                minX = it.left / w,
                maxX = it.right / w,
                midY = 1.0 - ((it.top + it.bottom) / 2.0) / h,
                height = (it.bottom - it.top) / h,
            )
        }
    }

    /** Lee [uri] y llama a [onDone] con `{"boxes": [...]}` (vacío si no se pudo leer). */
    fun read(context: Context, uri: Uri, onDone: (String) -> Unit) {
        val image = try {
            InputImage.fromFilePath(context, uri)
        } catch (e: Exception) {
            Log.w(TAG, "no se pudo abrir la imagen", e)
            onDone(toJson(emptyList()))
            return
        }
        // Una imagen girada se lee derecha: el ancho y el alto son los de la imagen ya girada.
        val turned = image.rotationDegrees == 90 || image.rotationDegrees == 270
        val width = if (turned) image.height else image.width
        val height = if (turned) image.width else image.height
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer.process(image)
            .addOnSuccessListener { text ->
                val lines = text.textBlocks.flatMap { block ->
                    block.lines.mapNotNull { line ->
                        val b = line.boundingBox ?: return@mapNotNull null
                        Line(line.text, b.left, b.top, b.right, b.bottom)
                    }
                }
                Log.d(TAG, "captura leída: ${lines.size} líneas")
                onDone(toJson(normalize(lines, width, height)))
            }
            .addOnFailureListener { e ->
                Log.w(TAG, "no se pudo leer el texto", e)
                onDone(toJson(emptyList()))
            }
            .addOnCompleteListener { recognizer.close() }
    }

    private fun toJson(boxes: List<Box>): String {
        val array = JSONArray()
        for (b in boxes) {
            array.put(
                JSONObject()
                    .put("text", b.text)
                    .put("minX", b.minX)
                    .put("maxX", b.maxX)
                    .put("midY", b.midY)
                    .put("height", b.height),
            )
        }
        return JSONObject().put("boxes", array).toString()
    }
}
