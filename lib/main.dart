import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path_provider/path_provider.dart';

import 'control_android.dart';
import 'paginas.dart';
import 'reproductor.dart';
import 'tema.dart';

// Los demás archivos importan solo "main.dart" y reciben todo esto
export 'control_android.dart';
export 'modelo.dart';
export 'opciones.dart';
export 'pantalla_artistas.dart';
export 'pantalla_principal.dart';
export 'reproductor.dart';
export 'tema.dart';
export 'widgets.dart';

// Licencias de las fuentes (la licencia OFL pide incluirlas con la app)
const licenciasFuentes = {
  'VT323': 'LICENCIA_fuente_texto_VT323_OFL.txt',
  'Press Start 2P': 'LICENCIA_fuente_titulo_PressStart2P_OFL.txt',
  'Fusion Pixel': 'LICENSE-OFL-FusionPixel.txt',
  'Galmuri': 'LICENSE.txt',
};

void registrarLicencias() {
  LicenseRegistry.addLicense(() async* {
    for (final licencia in licenciasFuentes.entries) {
      final texto =
          await rootBundle.loadString('assets/licencias/${licencia.value}');
      yield LicenseEntryWithLineBreaks([licencia.key], texto);
    }
  });
}

// El "control remoto" que Android usa (notificación, pantalla bloqueada)
late final ControlAndroid control;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized(); // prepara Flutter antes de usar plugins
  MediaKit.ensureInitialized(); // enciende el motor de audio (MPV)
  registrarLicencias();
  // OJO: este main() también lo ejecuta el servicio de audio de Android
  // SIN pantalla (por ejemplo, al tocar play en unos audífonos con la app
  // cerrada). Ahí no hay Activity y cosas como SystemChrome fallan, lo que
  // dejaba la app en blanco para siempre. Por eso la orientación (solo
  // vertical) se fija en el AndroidManifest, no aquí.

  final reproductor = Reproductor();
  await reproductor.cargar(); // recupera biblioteca, playlists, favoritas...

  final temporal = await getTemporaryDirectory();
  final sesion = await AudioSession.instance;
  await sesion.configure(const AudioSessionConfiguration.music());

  control = await AudioService.init(
    builder: () => ControlAndroid(reproductor, sesion, temporal),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.lias.xly.audio',
      androidNotificationChannelName: 'Reproducción',
      androidNotificationIcon: 'drawable/ic_stat_xly',
      // La notificación se queda aunque pauses (evita un error en Android 12+)
      androidStopForegroundOnPause: false,
    ),
  );

  ColoresDePortada(reproductor);
  runApp(MiApp(reproductor: reproductor));
}

class MiApp extends StatefulWidget {
  const MiApp({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<MiApp> createState() => _MiAppState();
}

class _MiAppState extends State<MiApp> {
  @override
  void initState() {
    super.initState();
    paletaActual.addListener(_repintar);
  }

  @override
  void dispose() {
    paletaActual.removeListener(_repintar);
    super.dispose();
  }

  // Los colores se leen al construir cada pieza: al cambiar la paleta hay que
  // volver a construirlas todas, también las de las pantallas ya abiertas
  void _repintar() {
    void marcar(Element e) {
      e.markNeedsBuild();
      e.visitChildren(marcar);
    }

    setState(() {});
    (context as Element).visitChildren(marcar);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Xly',
      debugShowCheckedModeBanner: false,
      // Agranda el texto, respetando el tamaño de letra del celular
      builder: (context, hijo) {
        final sistema = MediaQuery.textScalerOf(context).scale(1);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(
              (sistema * escalaTexto).clamp(1.0, 1.4),
            ),
          ),
          child: hijo!,
        );
      },
      theme: ThemeData(
        fontFamily: fuente,
        fontFamilyFallback: const [fuenteRespaldo],
        appBarTheme: AppBarTheme(
          titleTextStyle: estiloTitulo.copyWith(fontSize: 10),
        ),
        scaffoldBackgroundColor: colorFondo,
        colorScheme: ColorScheme.fromSeed(
          seedColor: colorAcento,
          brightness: Brightness.dark,
        ),
      ),
      home: PantallaInicio(reproductor: widget.reproductor),
    );
  }
}
