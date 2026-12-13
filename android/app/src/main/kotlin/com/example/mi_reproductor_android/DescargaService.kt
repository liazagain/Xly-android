package com.example.mi_reproductor_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

// Servicio en primer plano: mantiene vivas las descargas con la pantalla
// apagada o con Xly en segundo plano, y muestra el avance en una notificación.
// Android obliga a que un servicio así tenga notificación. Si las
// notificaciones de descargas están desactivadas se usa una mínima y silenciosa.
class DescargaService : Service() {

    companion object {
        private const val CANAL_AVANCE = "xly_descargas_avance"
        private const val CANAL_FONDO = "xly_descargas_fondo"
        private const val ID_NOTIFICACION = 4712

        @Volatile
        private var activo = false

        private fun construir(
            contexto: Context,
            titulo: String,
            texto: String,
            progreso: Int,
            avisar: Boolean,
        ): Notification {
            val gestor = contexto.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val canal = if (avisar) CANAL_AVANCE else CANAL_FONDO
            if (Build.VERSION.SDK_INT >= 26) {
                gestor.createNotificationChannel(
                    NotificationChannel(
                        canal,
                        if (avisar) "Avance de descargas" else "Descargas en segundo plano",
                        if (avisar) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_MIN,
                    )
                )
            }
            val abrir = contexto.packageManager.getLaunchIntentForPackage(contexto.packageName)
            val intencion = abrir?.let {
                PendingIntent.getActivity(contexto, 0, it, PendingIntent.FLAG_IMMUTABLE)
            }
            val constructor =
                if (Build.VERSION.SDK_INT >= 26) Notification.Builder(contexto, canal)
                else Notification.Builder(contexto)
            constructor
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentIntent(intencion)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
            if (avisar) {
                constructor.setContentTitle(titulo).setContentText(texto)
                if (progreso in 0..100) constructor.setProgress(100, progreso, false)
                else constructor.setProgress(0, 0, true)
            } else {
                constructor.setContentTitle("Xly").setContentText("Descargando en segundo plano")
                if (Build.VERSION.SDK_INT < 26) {
                    @Suppress("DEPRECATION")
                    constructor.setPriority(Notification.PRIORITY_MIN)
                }
            }
            return constructor.build()
        }

        // Arranca el servicio (hay que llamarlo con Xly a la vista)
        fun iniciar(contexto: Context, titulo: String, texto: String, progreso: Int, avisar: Boolean) {
            val intento = Intent(contexto, DescargaService::class.java)
                .putExtra("titulo", titulo)
                .putExtra("texto", texto)
                .putExtra("progreso", progreso)
                .putExtra("avisar", avisar)
            if (Build.VERSION.SDK_INT >= 26) contexto.startForegroundService(intento)
            else contexto.startService(intento)
        }

        // Cambia el texto y el porcentaje de la notificación ya mostrada.
        // Se usa notify() y no otro startService para que funcione también
        // con Xly en segundo plano.
        fun actualizar(contexto: Context, titulo: String, texto: String, progreso: Int, avisar: Boolean) {
            if (!activo || !avisar) return
            try {
                val gestor = contexto.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                gestor.notify(ID_NOTIFICACION, construir(contexto, titulo, texto, progreso, avisar))
            } catch (_: Throwable) {
            }
        }

        fun detener(contexto: Context) {
            contexto.stopService(Intent(contexto, DescargaService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notificacion = construir(
            this,
            intent?.getStringExtra("titulo") ?: "Descargando música",
            intent?.getStringExtra("texto") ?: "",
            intent?.getIntExtra("progreso", -1) ?: -1,
            intent?.getBooleanExtra("avisar", true) ?: true,
        )
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID_NOTIFICACION, notificacion, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID_NOTIFICACION, notificacion)
        }
        activo = true
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        activo = false
        stopForeground(STOP_FOREGROUND_REMOVE) // minSdk es 24 o más
        super.onDestroy()
    }
}
