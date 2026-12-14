package com.example.mi_reproductor_android

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors

// Usa AudioServiceActivity (no FlutterActivity) para que siga funcionando
// el audio en segundo plano. Aquí además se registra el canal "xly/descargas"
// que conecta Flutter con yt-dlp.
class MainActivity : AudioServiceActivity() {

    companion object {
        private const val CANAL = "xly/descargas"
        private const val CANAL_NOTIFICACIONES = "xly_descargas"
        private const val CODIGO_PERMISO_NOTIFICACIONES = 4711
        private val hilos = Executors.newCachedThreadPool()
        private val principal = Handler(Looper.getMainLooper())

        // Quita "(Official Video)", "[Lyrics]", etc. del título que se guarda en la etiqueta
        private val RUIDO_TITULO =
            """(?i)\s*[\(\[][^\)\]]*\b(official|oficial|lyrics?|letra|v[ií]deo|audio|visuali[sz]er)\b[^\)\]]*[\)\]]"""
    }

    private var metodos: MethodChannel? = null
    private var permisoPendiente: MethodChannel.Result? = null
    private var idNotificacion = 1000
    private val selector = SelectorMusica(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val canal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
        metodos = canal
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xly/telefono")
            .setMethodCallHandler(selector::atender)
        canal.setMethodCallHandler { call, result ->
            when (call.method) {
                "iniciar" -> correr(result) { iniciar(); true }
                "version" -> correr(result) {
                    iniciar()
                    YoutubeDL.getInstance().version(applicationContext) ?: ""
                }
                "actualizar" -> correr(result) {
                    iniciar()
                    YoutubeDL.getInstance()
                        .updateYoutubeDL(applicationContext, YoutubeDL.UpdateChannel.STABLE)
                        ?.name ?: "ALREADY_UP_TO_DATE"
                }
                "info" -> {
                    val url = call.argument<String>("url")!!
                    correr(result) { info(url) }
                }
                "buscar" -> {
                    val consulta = call.argument<String>("consulta")!!
                    val cantidad = call.argument<Int>("cantidad") ?: 8
                    correr(result) { buscar(consulta, cantidad) }
                }
                "playlist" -> {
                    val url = call.argument<String>("url")!!
                    correr(result) { playlist(url) }
                }
                "servicioIniciar", "servicioActualizar" -> {
                    val titulo = call.argument<String>("titulo") ?: ""
                    val texto = call.argument<String>("texto") ?: ""
                    val progreso = call.argument<Int>("progreso") ?: -1
                    val avisar = call.argument<Boolean>("avisar") ?: true
                    try {
                        if (call.method == "servicioIniciar") {
                            DescargaService.iniciar(applicationContext, titulo, texto, progreso, avisar)
                        } else {
                            DescargaService.actualizar(applicationContext, titulo, texto, progreso, avisar)
                        }
                        result.success(true)
                    } catch (_: Throwable) {
                        // sin servicio la descarga igual corre mientras la app esté abierta
                        result.success(false)
                    }
                }
                "servicioDetener" -> {
                    try {
                        DescargaService.detener(applicationContext)
                    } catch (_: Throwable) {
                    }
                    result.success(true)
                }
                "permisoNotificaciones" -> pedirPermisoNotificaciones(result)
                "notificar" -> {
                    val titulo = call.argument<String>("titulo") ?: ""
                    val texto = call.argument<String>("texto") ?: ""
                    notificar(titulo, texto)
                    result.success(true)
                }
                "descargar" -> {
                    val id = call.argument<String>("id")!!
                    val url = call.argument<String>("url")!!
                    val carpeta = call.argument<String>("carpeta")!!
                    val nombre = call.argument<String>("nombre")!!
                    val formato = call.argument<String>("formato")!!
                    correr(result) { descargar(id, url, carpeta, nombre, formato); true }
                }
                "cancelar" -> {
                    val id = call.argument<String>("id")!!
                    result.success(YoutubeDL.getInstance().destroyProcessById(id))
                }
                else -> result.notImplemented()
            }
        }
    }

    // Corre el trabajo pesado fuera del hilo principal y devuelve el resultado a Flutter
    private fun <T> correr(result: MethodChannel.Result, trabajo: () -> T) {
        hilos.execute {
            try {
                val valor = trabajo()
                principal.post { result.success(valor) }
            } catch (e: YoutubeDL.CanceledException) {
                principal.post { result.error("cancelado", "Descarga cancelada", null) }
            } catch (e: Throwable) {
                principal.post { result.error("fallo", describir(e), null) }
            }
        }
    }

    // Texto del error con su tipo y su causa. Algunos errores (como
    // ExceptionInInitializerError) no traen mensaje y la causa real es lo útil.
    private fun describir(e: Throwable): String {
        val causa = generateSequence(e) { it.cause }.last()
        val base = e.message ?: e.javaClass.simpleName
        return if (causa !== e) "$base (causa: ${causa.javaClass.simpleName}: ${causa.message})" else base
    }

    // Ambas son seguras de llamar varias veces: solo la primera vez hacen trabajo
    private fun iniciar() {
        YoutubeDL.getInstance().init(applicationContext)
        FFmpeg.getInstance().init(applicationContext)
    }

    // Busca en YouTube (sin descargar nada) y devuelve hasta [cantidad] resultados
    private fun buscar(consulta: String, cantidad: Int): List<Map<String, Any?>> {
        iniciar()
        val pedido = YoutubeDLRequest("ytsearch${cantidad.coerceIn(1, 25)}:$consulta")
        pedido.addOption("--flat-playlist") // solo la lista, sin abrir cada video: es rápido
        pedido.addOption("--dump-json")
        val salida = YoutubeDL.getInstance().execute(pedido, null, null).out

        fun JSONObject.texto(clave: String) = if (isNull(clave)) "" else optString(clave)

        val lista = mutableListOf<Map<String, Any?>>()
        for (linea in salida.lineSequence()) {
            val bruto = linea.trim()
            if (!bruto.startsWith("{")) continue
            try {
                val j = JSONObject(bruto)
                val id = j.texto("id")
                var url = j.texto("url")
                if (!url.startsWith("http")) url = "https://www.youtube.com/watch?v=$id"
                val miniaturas = j.optJSONArray("thumbnails")
                var miniatura = j.texto("thumbnail")
                if (miniatura.isEmpty() && miniaturas != null && miniaturas.length() > 0) {
                    miniatura = miniaturas.getJSONObject(miniaturas.length() - 1).texto("url")
                }
                lista.add(
                    mapOf(
                        "titulo" to j.texto("title"),
                        "canal" to j.texto("channel").ifEmpty { j.texto("uploader") },
                        "duracion" to (if (j.isNull("duration")) 0 else j.optDouble("duration", 0.0).toInt()),
                        "miniatura" to miniatura.ifEmpty { null },
                        "url" to url,
                        "verificado" to j.optBoolean("channel_is_verified", false),
                    )
                )
            } catch (_: Exception) {
                // una línea rara no debe tumbar toda la búsqueda
            }
        }
        return lista
    }

    // Lee una playlist de YouTube / YouTube Music (sin descargar nada): solo el
    // nombre y la lista de videos con su título, canal y duración
    private fun playlist(url: String): Map<String, Any?> {
        iniciar()
        val pedido = YoutubeDLRequest(url)
        pedido.addOption("--flat-playlist") // solo la lista, sin abrir cada video
        pedido.addOption("--yes-playlist")
        pedido.addOption("--dump-single-json")
        val salida = YoutubeDL.getInstance().execute(pedido, null, null).out
        val linea = salida.lineSequence().map { it.trim() }.firstOrNull { it.startsWith("{") }
            ?: throw IllegalStateException("YouTube no devolvió la lista")
        val datos = JSONObject(linea)

        fun JSONObject.textoDe(clave: String) = if (isNull(clave)) "" else optString(clave)

        val entradas = mutableListOf<Map<String, Any?>>()
        val bruto = datos.optJSONArray("entries")
        if (bruto != null) {
            for (i in 0 until bruto.length()) {
                try {
                    val j = bruto.optJSONObject(i) ?: continue
                    val id = j.textoDe("id")
                    var enlace = j.textoDe("url")
                    if (!enlace.startsWith("http")) enlace = "https://www.youtube.com/watch?v=$id"
                    entradas.add(
                        mapOf(
                            "titulo" to j.textoDe("title"),
                            "canal" to j.textoDe("channel").ifEmpty { j.textoDe("uploader") },
                            "duracion" to (if (j.isNull("duration")) 0 else j.optDouble("duration", 0.0).toInt()),
                            "url" to enlace,
                        )
                    )
                } catch (_: Exception) {
                    // una entrada rara no debe tumbar toda la lista
                }
            }
        }
        return mapOf(
            "nombre" to datos.textoDe("title"),
            "entradas" to entradas,
        )
    }

    // Android 13+ pide permiso para mostrar notificaciones
    private fun pedirPermisoNotificaciones(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        permisoPendiente?.success(false)
        permisoPendiente = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), CODIGO_PERMISO_NOTIFICACIONES)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        selector.alResponderPermiso(requestCode, grantResults)
        if (requestCode == CODIGO_PERMISO_NOTIFICACIONES) {
            permisoPendiente?.success(
                grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            )
            permisoPendiente = null
        }
    }

    // Notificación simple de "descarga lista" (al tocarla se abre Xly)
    private fun notificar(titulo: String, texto: String) {
        try {
            val gestor = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 26) {
                gestor.createNotificationChannel(
                    NotificationChannel(
                        CANAL_NOTIFICACIONES,
                        "Descargas",
                        NotificationManager.IMPORTANCE_DEFAULT,
                    )
                )
            }
            val abrir = packageManager.getLaunchIntentForPackage(packageName)
            val intencion = abrir?.let {
                PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
            }
            val constructor =
                if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CANAL_NOTIFICACIONES)
                else Notification.Builder(this)
            val notificacion = constructor
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(titulo)
                .setContentText(texto)
                .setAutoCancel(true)
                .setContentIntent(intencion)
                .build()
            gestor.notify(idNotificacion++, notificacion)
        } catch (_: Throwable) {
            // si no se puede mostrar el aviso, la descarga igual quedó guardada
        }
    }

    private fun info(url: String): Map<String, Any?> {
        iniciar()
        val pedido = YoutubeDLRequest(url)
        pedido.addOption("--no-playlist")
        val datos = YoutubeDL.getInstance().getInfo(pedido)
        return mapOf(
            "titulo" to (datos.title ?: ""),
            "canal" to (datos.uploader ?: ""),
            "duracion" to datos.duration,
            "miniatura" to datos.thumbnail,
        )
    }

    private fun descargar(id: String, url: String, carpeta: String, nombre: String, formato: String) {
        iniciar()
        val pedido = YoutubeDLRequest(url)
        pedido.addOption("--no-playlist")
        // formato: mp3, opus (se guarda como .ogg), flac o m4a
        val selector = when (formato) {
            "m4a" -> "bestaudio[ext=m4a]/bestaudio/best"
            "opus" -> "bestaudio[acodec=opus]/bestaudio/best"
            else -> "bestaudio/best"
        }
        pedido.addOption("-f", selector)
        pedido.addOption("-x")
        pedido.addOption("--audio-format", formato)
        // la calidad solo aplica a formatos con pérdida que se recodifican
        if (formato == "mp3" || formato == "m4a") pedido.addOption("--audio-quality", "0")
        pedido.addOption("--embed-metadata")
        pedido.addOption("--embed-thumbnail") // la portada queda dentro del archivo
        pedido.addOption("--convert-thumbnails", "jpg")
        pedido.addOption("--no-mtime")
        // "Artista - Título" en el título -> se separa en artista y título
        pedido.addOption("--parse-metadata", "title:%(artist)s - %(title)s")
        pedido.addCommands(listOf("--replace-in-metadata", "title", RUIDO_TITULO, ""))
        pedido.addOption("-o", "$carpeta/$nombre.%(ext)s")

        YoutubeDL.getInstance().execute(pedido, id) { progreso, eta, _ ->
            principal.post {
                metodos?.invokeMethod(
                    "progreso",
                    mapOf("id" to id, "progreso" to progreso.toDouble(), "eta" to eta.toInt()),
                )
            }
        }
    }
}
