package com.example.mi_reproductor_android

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// Canal "xly/telefono": lista la música del teléfono y copia las elegidas
class SelectorMusica(private val actividad: Activity) {

    companion object {
        private const val CODIGO_PERMISO = 4712
        private val hilo = Executors.newSingleThreadExecutor()
        private val principal = Handler(Looper.getMainLooper())
    }

    private var pendiente: MethodChannel.Result? = null

    // Android 13 cambió el permiso para leer música
    private val permiso: String
        get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    fun atender(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "listar" -> {
                if (actividad.checkSelfPermission(permiso) == PackageManager.PERMISSION_GRANTED) {
                    correr(result) { listar() }
                } else {
                    pendiente?.error("sin_permiso", "Sin permiso", null)
                    pendiente = result
                    actividad.requestPermissions(arrayOf(permiso), CODIGO_PERMISO)
                }
            }
            "copiar" -> {
                val id = call.argument<Number>("id")!!.toLong()
                val destino = call.argument<String>("destino")!!
                correr(result) { copiar(id, destino); true }
            }
            else -> result.notImplemented()
        }
    }

    fun alResponderPermiso(codigo: Int, respuestas: IntArray) {
        if (codigo != CODIGO_PERMISO) return
        val result = pendiente ?: return
        pendiente = null
        if (respuestas.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            correr(result) { listar() }
        } else {
            result.error("sin_permiso", "Sin permiso", null)
        }
    }

    private fun <T> correr(result: MethodChannel.Result, trabajo: () -> T) {
        hilo.execute {
            try {
                val valor = trabajo()
                principal.post { result.success(valor) }
            } catch (e: Throwable) {
                principal.post { result.error("fallo", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun listar(): List<Map<String, Any?>> {
        val columnas = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DURATION,
        )
        val lista = mutableListOf<Map<String, Any?>>()
        actividad.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            columnas,
            "${MediaStore.Audio.Media.IS_MUSIC} != 0",
            null,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE",
        )?.use { c ->
            while (c.moveToNext()) {
                val nombre = c.getString(1) ?: continue
                lista.add(
                    mapOf(
                        "id" to c.getLong(0),
                        "nombre" to nombre,
                        "titulo" to c.getString(2),
                        "artista" to c.getString(3),
                        "tamano" to c.getLong(4),
                        "duracion" to c.getLong(5) / 1000, // viene en milisegundos
                    )
                )
            }
        }
        return lista
    }

    private fun copiar(id: Long, destino: String) {
        val origen = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
        // A un temporal primero, para no dejar canciones a medias
        val parcial = File("$destino.part")
        try {
            val entrada = actividad.contentResolver.openInputStream(origen)
                ?: throw IllegalStateException("No se pudo abrir el archivo")
            entrada.use { e -> parcial.outputStream().use { s -> e.copyTo(s) } }
            if (!parcial.renameTo(File(destino))) {
                throw IllegalStateException("No se pudo guardar la copia")
            }
        } finally {
            if (parcial.exists()) parcial.delete()
        }
    }
}
