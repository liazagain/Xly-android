package com.example.mi_reproductor_android

import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

// Usa AudioServiceActivity (no FlutterActivity) para que siga funcionando
// el audio en segundo plano. Aquí además se registra el canal "xly/descargas"
// que conecta Flutter con yt-dlp.
class MainActivity : AudioServiceActivity() {

    companion object {
        private const val CANAL = "xly/descargas"
        private val hilos = Executors.newCachedThreadPool()
        private val principal = Handler(Looper.getMainLooper())

        // Quita "(Official Video)", "[Lyrics]", etc. del título que se guarda en la etiqueta
        private val RUIDO_TITULO =
            """(?i)\s*[\(\[][^\)\]]*\b(official|oficial|lyrics?|letra|v[ií]deo|audio|visuali[sz]er)\b[^\)\]]*[\)\]]"""
    }

    private var metodos: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val canal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
        metodos = canal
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
        pedido.addOption("-f", "bestaudio[ext=m4a]/bestaudio/best")
        pedido.addOption("-x")
        pedido.addOption("--audio-format", formato) // m4a o mp3
        pedido.addOption("--audio-quality", "0")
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
