// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actualizador.dart';
import 'descargas.dart';
import 'lrc.dart';
import 'pantalla_letra.dart';
import 'recargar.dart';
import 'elegir_musica.dart';
import 'texto_etiquetas.dart';

// =============================================================
//  COLORES Y FUENTE (cámbialos aquí y cambia toda la app)
// =============================================================
const colorFondo = Color(0xFF2E2521); // café oscuro del fondo
const colorBoton = Color(0xFF453832); // círculos de los botones
const colorMarco = Color(0xFF4A3D37); // franja detrás de la portada
const colorAcento = Color(0xFF5FE0CB); // turquesa (barra de progreso, letras)
const colorDurazno = Color(0xFFF4A27E); // botón de play y modos activos
const colorFavorito = Color(0xFFFF7A93); // rosado del corazón y "Salir"
const colorTexto = Color(0xFFF2ECE8);
const colorTextoSuave = Color(0xFFBFB3AC);
const fuente = 'VT323'; // texto normal
const fuenteTitulo = 'PressStart2P'; // títulos
const fuenteRespaldo = 'FusionPixel'; // japonés, chino, coreano...
const escalaTexto = 1.2; // VT323 se ve pequeña, se agranda un poco

// Estilo para títulos (PressStart2P es muy ancha: usa tamaños chicos)
const estiloTitulo = TextStyle(
  fontFamily: fuenteTitulo,
  fontFamilyFallback: [fuenteRespaldo],
  color: colorTexto,
);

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

// Velocidades que aparecen en el menú del botón "1x"
const velocidades = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

// El "control remoto" que Android usa (notificación, pantalla bloqueada)
late final ControlAndroid control;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized(); // prepara Flutter antes de usar plugins
  MediaKit.ensureInitialized(); // enciende el motor de audio (MPV)
  registrarLicencias();
  // Solo vertical: en horizontal la pantalla principal no cabe
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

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

  runApp(MiApp(reproductor: reproductor));
}

class MiApp extends StatelessWidget {
  const MiApp({super.key, required this.reproductor});

  final Reproductor reproductor;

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
      home: PantallaPrincipal(reproductor: reproductor),
    );
  }
}

// =============================================================
//  SEGUNDO PLANO (Android): reemplaza a la bandeja de Windows.
//  Publica lo que suena en una notificación y recibe los botones
//  de la notificación, la pantalla bloqueada y los audífonos.
// =============================================================
class ControlAndroid extends BaseAudioHandler with SeekHandler {
  ControlAndroid(this.r, this.sesion, this.temporal) {
    r.addListener(_publicar);

    // Llamadas, alarmas, otras apps que usan el audio...
    sesion.interruptionEventStream.listen((evento) {
      final bajar = evento.type == AudioInterruptionType.duck;
      if (evento.begin) {
        if (bajar) {
          r.player.setVolume(r.volumen * 0.3);
        } else if (r.sonando) {
          _pausadoPorInterrupcion = true;
          r.pausar();
        }
      } else {
        if (bajar) {
          r.player.setVolume(r.volumen);
        } else if (_pausadoPorInterrupcion &&
            evento.type == AudioInterruptionType.pause) {
          r.reanudar();
        }
        _pausadoPorInterrupcion = false;
      }
    });

    // Se desconectaron los audífonos: pausa para que no suene en voz alta
    sesion.becomingNoisyEventStream.listen((_) => r.pausar());
  }

  final Reproductor r;
  final AudioSession sesion;
  final Directory temporal;

  bool _pausadoPorInterrupcion = false;
  bool _apagado = false; // true después de "Salir"

  // Lo último que se le contó a Android (para no repetirlo a cada rato)
  String? _clave;
  Duration _posicionAvisada = Duration.zero;
  DateTime _horaAviso = DateTime.now();
  bool _sonabaAntes = false;

  void _publicar() {
    if (_apagado && !r.sonando) return;
    _apagado = false;

    final c = r.cancionActual;
    final clave = '${c?.ruta}|${r.sonando}|${r.termino}|${r.velocidad}|'
        '${r.duracion.inSeconds}';

    // El reproductor avisa muchas veces por segundo. Android calcula solo el
    // avance, así que solo avisamos si algo cambió o si hubo un salto.
    final pasado = DateTime.now().difference(_horaAviso);
    final esperada = _posicionAvisada +
        (_sonabaAntes ? pasado * r.velocidad : Duration.zero);
    final salto = (r.posicion - esperada).inMilliseconds.abs() > 1500;
    if (clave == _clave && !salto) return;

    _clave = clave;
    _posicionAvisada = r.posicion;
    _horaAviso = DateTime.now();
    if (r.sonando && !_sonabaAntes) sesion.setActive(true); // pide el audio
    _sonabaAntes = r.sonando;

    mediaItem.add(c == null
        ? null
        : MediaItem(
            id: c.ruta,
            title: c.titulo,
            artist: c.artista,
            album: c.album.isEmpty ? null : c.album,
            duration: r.duracion,
            artUri: _portadaComoArchivo(c),
          ));

    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        r.sonando ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: c == null
          ? AudioProcessingState.idle
          : r.termino
              ? AudioProcessingState.completed
              : AudioProcessingState.ready,
      playing: r.sonando,
      updatePosition: r.posicion,
      speed: r.velocidad,
    ));
  }

  // La notificación no acepta bytes: necesita un archivo con la portada
  Uri? _portadaComoArchivo(Cancion c) {
    final bytes = c.portada;
    if (bytes == null) return null;
    try {
      final archivo = File('${temporal.path}/portada_${c.ruta.hashCode}.img');
      if (!archivo.existsSync()) archivo.writeAsBytesSync(bytes);
      return archivo.uri;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> play() => r.reanudar();

  @override
  Future<void> pause() => r.pausar();

  @override
  Future<void> seek(Duration position) => r.buscar(position);

  @override
  Future<void> skipToNext() => r.siguiente();

  @override
  Future<void> skipToPrevious() => r.anterior();

  @override
  Future<void> stop() async {
    _apagado = true;
    _clave = null;
    await r.pausar();
    await super.stop(); // quita la notificación
  }
}

// Botón "Salir": detiene la música y cierra la app
Future<void> salirDeVerdad(Reproductor r) async {
  await control.stop();
  await SystemNavigator.pop();
}

// =============================================================
//  LETRAS (formato .lrc)
// =============================================================
// Lee bytes como texto: primero UTF-8, si falla usa Latin-1
String decodificarTexto(List<int> bytes) {
  String texto;
  try {
    texto = utf8.decode(bytes);
  } catch (_) {
    texto = latin1.decode(bytes);
  }
  return texto.replaceFirst('\uFEFF', ''); // quita la marca BOM
}

List<LineaLetra> leerLrcDeArchivo(String ruta) {
  try {
    final archivo = File(ruta);
    if (archivo.existsSync()) {
      return parsearLrc(decodificarTexto(archivo.readAsBytesSync()));
    }
  } catch (_) {
    // Si falla, simplemente no hay letra
  }
  return const [];
}

// Busca un .lrc con el mismo nombre que el audio (cancion.mp3 -> cancion.lrc)
List<LineaLetra> buscarLrcJunto(String ruta) {
  final base = ruta.replaceAll(RegExp(r'\.[^.\\/]+$'), '');
  return leerLrcDeArchivo('$base.lrc');
}

// =============================================================
//  DATOS DE UNA CANCIÓN (sacados de la metadata del archivo)
// =============================================================
class Cancion {
  const Cancion({
    required this.ruta,
    required this.titulo,
    required this.artista,
    this.album = '',
    this.portada,
    this.letra = const [],
  });

  final String ruta; // dónde está el archivo
  final String titulo;
  final String artista;
  final String album; // '' = sin álbum
  final Uint8List? portada; // la imagen en bytes (null = no tiene)
  final List<LineaLetra> letra; // vacía = sin letra

  Cancion conLetra(List<LineaLetra> nueva) => Cancion(
        ruta: ruta,
        titulo: titulo,
        artista: artista,
        album: album,
        portada: portada,
        letra: nueva,
      );
}

// Lee la metadata de un archivo. Si no tiene etiquetas, intenta
// sacar "Artista - Título" del nombre del archivo.
Cancion leerCancion(String ruta) {
  final archivo = ruta.split(RegExp(r'[\\/]')).last;
  final sinExtension = archivo.replaceAll(RegExp(r'\.[^.]+$'), '');

  String tituloDelNombre = sinExtension;
  String? artistaDelNombre;
  final partes = sinExtension.split(' - ');
  if (partes.length >= 2) {
    artistaDelNombre = partes.first.trim();
    tituloDelNombre = partes.sublist(1).join(' - ').trim();
  }

  String? titulo;
  String? artista;
  String? album;
  Uint8List? portada;
  try {
    // Nombre, artista y álbum se leen aparte: ver texto_etiquetas.dart
    final textos = leerTextosId3(File(ruta));
    titulo = textos?.titulo;
    artista = textos?.artista;
    album = textos?.album;
    final datos = readMetadata(File(ruta), getImage: true);
    titulo ??= arreglarTexto(datos.title);
    artista ??= arreglarTexto(datos.artist);
    album ??= arreglarTexto(datos.album);
    if (datos.pictures.isNotEmpty) portada = datos.pictures.first.bytes;
  } catch (_) {
    // Archivo sin etiquetas o formato raro: usamos el nombre del archivo
  }

  bool vacio(String? texto) => texto == null || texto.trim().isEmpty;

  return Cancion(
    ruta: ruta,
    titulo: vacio(titulo) ? tituloDelNombre : titulo!.trim(),
    artista: vacio(artista)
        ? (artistaDelNombre ?? 'Artista desconocido')
        : artista!.trim(),
    album: vacio(album) ? '' : album!.trim(),
    portada: portada,
    letra: buscarLrcJunto(ruta),
  );
}

// Lee varias canciones en "segundo plano" (otro hilo) para que la
// ventana no se congele mientras saca las portadas.
Future<List<Cancion>> leerEnSegundoPlano(List<String> rutas) {
  return Isolate.run(() => rutas.map(leerCancion).toList());
}

// 185 segundos -> "3:05"
String formato(Duration d) {
  final segundos = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '${d.inMinutes}:$segundos';
}

// 1.0 -> "1x", 1.25 -> "1.25x"
String formatoVelocidad(double v) {
  final texto = v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  return '${texto}x';
}

String textoCanciones(int n) => n == 1 ? '1 canción' : '$n canciones';

// =============================================================
//  CARPETA PROPIA: Android no deja guardar la ruta original de
//  un archivo elegido, así que copiamos cada canción a la app.
// =============================================================
const extensionesAudio = ['mp3', 'wav', 'm4a', 'flac', 'ogg'];

Future<Directory> carpetaMusica() async {
  final base = await getApplicationDocumentsDirectory();
  return Directory('${base.path}/musica').create(recursive: true);
}

// "cancion.mp3" -> "cancion"
String sinExtension(String ruta) =>
    ruta.replaceAll(RegExp(r'\.[^.\\/]+$'), '');

// Copia un archivo elegido y devuelve su ruta definitiva
// Dónde va la copia de un archivo y si ya la teníamos.
// Mismo nombre y mismo tamaño = ya la teníamos.
// Mismo nombre pero otro tamaño = es otra canción: "nombre (2).mp3"
(File, bool) destinoEnLaApp(Directory carpeta, String nombre, int? tamano) {
  final base = sinExtension(nombre);
  final extension = nombre.substring(base.length); // incluye el punto
  final esLetra = extension.toLowerCase() == '.lrc';

  var destino = File('${carpeta.path}/$nombre');
  var numero = 2;
  while (!esLetra && destino.existsSync()) {
    if (destino.lengthSync() == tamano) return (destino, true);
    destino = File('${carpeta.path}/$base ($numero)$extension');
    numero++;
  }
  return (destino, false);
}

Future<String> copiarALaApp(PlatformFile elegido, Directory carpeta) async {
  final tamano = await elegido.length();
  final (destino, yaEstaba) = destinoEnLaApp(carpeta, elegido.name, tamano);
  if (yaEstaba) return destino.path;

  // Se copia a un archivo temporal para no dejar canciones a medias
  final parcial = File('${destino.path}.part');
  final salida = parcial.openWrite();
  try {
    await salida.addStream(elegido.readAsByteStream());
  } finally {
    await salida.close();
  }
  await parcial.rename(destino.path);
  return destino.path;
}

// =============================================================
//  PLAYLIST (lista que crea el usuario)
// =============================================================
class Playlist {
  Playlist({
    required this.id,
    required this.nombre,
    this.descripcion = '',
    List<String>? rutas,
  }) : rutas = rutas ?? [];

  final String id;
  final String nombre;
  final String descripcion;
  final List<String> rutas; // rutas de los archivos, en orden

  Map<String, dynamic> aJson() => {
        'id': id,
        'nombre': nombre,
        'descripcion': descripcion,
        'rutas': rutas,
      };

  factory Playlist.deJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        nombre: j['nombre'] as String,
        descripcion: (j['descripcion'] as String?) ?? '',
        rutas: List<String>.from(j['rutas'] as List),
      );
}

// =============================================================
//  EL REPRODUCTOR (toda la lógica, separada de las pantallas)
//  ChangeNotifier = avisa a las pantallas cuando algo cambia
// =============================================================
enum Repetir { nada, todas, una }

class Reproductor extends ChangeNotifier {
  Reproductor() {
    _avisos.add(player.stream.playing.listen((valor) {
      sonando = valor;
      notifyListeners();
    }));
    _avisos.add(player.stream.position.listen((valor) {
      posicion = valor;
      notifyListeners();
    }));
    _avisos.add(player.stream.duration.listen((valor) {
      duracion = valor;
      notifyListeners();
    }));
    _avisos.add(player.stream.completed.listen((valor) {
      if (valor) _alTerminar();
    }));
  }

  final Player player = Player();

  // Biblioteca = todas las canciones que agregaste.
  // Cola = la lista que está sonando ahora (una playlist, favoritas, etc.)
  final List<Cancion> biblioteca = [];
  final List<Cancion> cola = [];
  final Set<String> favoritas = {}; // rutas
  final Map<String, int> reproducciones = {}; // ruta -> veces reproducida
  final List<Playlist> playlists = [];
  final Map<String, String> _letrasManuales = {}; // ruta audio -> ruta .lrc

  final List<StreamSubscription> _avisos = [];
  final Random _azar = Random();
  SharedPreferences? _prefs;
  Timer? _temporizadorVolumen;
  bool _bibliotecaLista = false; // true cuando ya se cargó la guardada

  // La pantalla pone aquí cómo mostrar errores
  void Function(String mensaje)? alError;

  String? listaActivaId; // de qué lista viene la cola (para resaltarla)
  int? actual; // posición dentro de la cola (null = ninguna)
  bool sonando = false;
  bool termino = false;
  bool leyendoArchivos = false; // true mientras lee la metadata
  String avanceAgregar = ''; // "Añadiendo 3 de 20" mientras copia
  bool _cargando = false;

  Duration posicion = Duration.zero;
  Duration duracion = Duration.zero;

  double volumen = 100;
  double _volumenAntes = 100;

  bool aleatorio = false;
  Repetir repetir = Repetir.nada;

  // Opciones
  double velocidad = 1.0;
  bool cambiarTono = false; // false = el tono se mantiene al cambiar velocidad
  bool mostrarLetras = true;

  // true mientras se sincroniza: al terminar no pasa a la siguiente
  bool detenerAlTerminar = false;

  Cancion? get cancionActual => actual == null ? null : cola[actual!];

  // La línea de letra que toca ahora mismo (null = no hay)
  String? get lineaActual {
    if (!mostrarLetras) return null;
    final cancion = cancionActual;
    if (cancion == null || cancion.letra.isEmpty) return null;
    String? texto;
    for (final linea in cancion.letra) {
      if (linea.tiempo <= posicion) {
        texto = linea.texto;
      } else {
        break;
      }
    }
    return (texto == null || texto.isEmpty) ? null : texto;
  }

  // ---------- Listas derivadas ----------

  bool esFavorita(Cancion c) => favoritas.contains(c.ruta);

  List<Cancion> get favoritasLista =>
      biblioteca.where((c) => favoritas.contains(c.ruta)).toList();

  List<Cancion> get masEscuchadas {
    final lista =
        biblioteca.where((c) => (reproducciones[c.ruta] ?? 0) > 0).toList();
    lista.sort(
      (a, b) => (reproducciones[b.ruta] ?? 0)
          .compareTo(reproducciones[a.ruta] ?? 0),
    );
    return lista.take(25).toList();
  }

  // artista -> sus canciones (ordenado alfabéticamente)
  Map<String, List<Cancion>> get artistas {
    final mapa = <String, List<Cancion>>{};
    for (final c in biblioteca) {
      mapa.putIfAbsent(c.artista, () => []).add(c);
    }
    final claves = mapa.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final k in claves) k: mapa[k]!};
  }

  int get totalAlbumes => biblioteca
      .where((c) => c.album.isNotEmpty)
      .map((c) => '${c.artista}|${c.album}')
      .toSet()
      .length;

  List<Cancion> cancionesDe(Playlist p) {
    final porRuta = {for (final c in biblioteca) c.ruta: c};
    return [
      for (final ruta in p.rutas)
        if (porRuta.containsKey(ruta)) porRuta[ruta]!,
    ];
  }

  // ---------- Guardar y cargar (para que no se pierda al cerrar) ----------

  Future<void> cargar() async {
    final prefs = _prefs = await SharedPreferences.getInstance();

    volumen = prefs.getDouble('volumen') ?? 100;
    player.setVolume(volumen);
    mostrarLetras = prefs.getBool('mostrarLetras') ?? true;
    cambiarTono = prefs.getBool('cambiarTono') ?? false;
    favoritas.addAll(prefs.getStringList('favoritas') ?? []);

    try {
      final json = prefs.getString('reproducciones');
      if (json != null) {
        (jsonDecode(json) as Map<String, dynamic>)
            .forEach((k, v) => reproducciones[k] = v as int);
      }
    } catch (_) {}
    try {
      final json = prefs.getString('playlists');
      if (json != null) {
        for (final p in jsonDecode(json) as List) {
          playlists.add(Playlist.deJson(p as Map<String, dynamic>));
        }
      }
    } catch (_) {}
    try {
      final json = prefs.getString('letras');
      if (json != null) {
        (jsonDecode(json) as Map<String, dynamic>)
            .forEach((k, v) => _letrasManuales[k] = v as String);
      }
    } catch (_) {}

    await _aplicarTono();

    // La biblioteca se lee en segundo plano para que la ventana abra rápido
    final rutas = (prefs.getStringList('biblioteca') ?? [])
        .where((ruta) => File(ruta).existsSync())
        .toList();
    if (rutas.isEmpty) {
      _bibliotecaLista = true;
    } else {
      unawaited(_cargarBiblioteca(rutas));
    }
  }

  Future<void> _cargarBiblioteca(List<String> rutas) async {
    leyendoArchivos = true;
    notifyListeners();
    try {
      var cargadas = await leerEnSegundoPlano(rutas);
      cargadas = [
        for (final c in cargadas)
          if (_letrasManuales.containsKey(c.ruta))
            c.conLetra(leerLrcDeArchivo(_letrasManuales[c.ruta]!))
          else
            c,
      ];
      final existentes = biblioteca.map((c) => c.ruta).toSet();
      biblioteca.insertAll(
        0,
        cargadas.where((c) => !existentes.contains(c.ruta)),
      );
    } catch (e) {
      alError?.call('No se pudo cargar la biblioteca: $e');
    }
    _bibliotecaLista = true;
    leyendoArchivos = false;
    _guardar();
    notifyListeners();
  }

  void _guardar() {
    final p = _prefs;
    if (p == null) return;
    // Mientras la biblioteca guardada no termina de cargar, no la
    // sobreescribimos (si no, se borraría)
    if (_bibliotecaLista) {
      p.setStringList('biblioteca', biblioteca.map((c) => c.ruta).toList());
    }
    p.setStringList('favoritas', favoritas.toList());
    p.setString('reproducciones', jsonEncode(reproducciones));
    p.setString(
        'playlists', jsonEncode(playlists.map((e) => e.aJson()).toList()));
    p.setString('letras', jsonEncode(_letrasManuales));
  }

  // ---------- Biblioteca ----------

  Future<void> agregarCanciones() async {
    if (leyendoArchivos) return;
    // Se permite cualquier tipo para poder marcar también los .lrc
    final elegidos = await FilePicker.pickFiles(type: FileType.any);
    await _copiarYAgregar([
      for (final f in elegidos)
        (f.name, (Directory carpeta) => copiarALaApp(f, carpeta)),
    ]);
  }

  // Las marcadas en la lista de música del teléfono
  Future<void> agregarDelTelefono(List<AudioTelefono> elegidas) async {
    if (leyendoArchivos) return;
    await _copiarYAgregar([
      for (final a in elegidas)
        (
          a.nombre,
          (Directory carpeta) async {
            final (destino, yaEstaba) =
                destinoEnLaApp(carpeta, a.nombre, a.tamano);
            if (!yaEstaba) {
              await canalTelefono.invokeMethod(
                  'copiar', {'id': a.id, 'destino': destino.path});
            }
            return destino.path;
          },
        ),
    ]);
  }

  // Copia cada archivo por separado: si uno falla, los demás se agregan
  Future<void> _copiarYAgregar(
    List<(String, Future<String> Function(Directory))> archivos,
  ) async {
    if (archivos.isEmpty) return;

    leyendoArchivos = true;
    notifyListeners();
    final fallidos = <String>[];
    try {
      final carpeta = await carpetaMusica();
      final existentes = biblioteca.map((c) => c.ruta).toSet();
      final rutas = <String>{};
      var numero = 0;
      for (final (nombre, copiar) in archivos) {
        numero++;
        if (archivos.length > 1) {
          avanceAgregar = 'Añadiendo $numero de ${archivos.length}';
          notifyListeners();
        }
        final extension = nombre.split('.').last.toLowerCase();
        final esLetra = extension == 'lrc';
        if (!esLetra && !extensionesAudio.contains(extension)) continue;
        try {
          final ruta = await copiar(carpeta);
          if (!esLetra && !existentes.contains(ruta)) rutas.add(ruta);
        } catch (_) {
          fallidos.add(nombre);
        }
      }

      // Canciones que ya estaban y ahora recibieron su .lrc
      for (var i = 0; i < biblioteca.length; i++) {
        if (biblioteca[i].letra.isNotEmpty) continue;
        final letra = buscarLrcJunto(biblioteca[i].ruta);
        if (letra.isEmpty) continue;
        final nueva = biblioteca[i].conLetra(letra);
        biblioteca[i] = nueva;
        final iCola = cola.indexWhere((c) => c.ruta == nueva.ruta);
        if (iCola != -1) cola[iCola] = nueva;
      }

      if (rutas.isNotEmpty) {
        final nuevas = await leerEnSegundoPlano(rutas.toList());
        biblioteca.addAll(nuevas);
        if (listaActivaId == 'biblioteca') cola.addAll(nuevas);
        _guardar();
      }
    } catch (e) {
      alError?.call('No se pudieron agregar los archivos: $e');
    }
    if (fallidos.isNotEmpty) {
      alError?.call('No se pudieron agregar ${fallidos.length}: '
          '${fallidos.take(3).join(', ')}');
    }
    avanceAgregar = '';
    leyendoArchivos = false;
    notifyListeners();
  }

  // Agrega a la biblioteca un archivo que ya está en la carpeta de la app
  // (por ejemplo, una descarga). Si tiene un .lrc con el mismo nombre, lo toma.
  Future<void> agregarRuta(String ruta) async {
    if (biblioteca.any((c) => c.ruta == ruta)) return;
    try {
      final nuevas = await leerEnSegundoPlano([ruta]);
      biblioteca.addAll(nuevas);
      if (listaActivaId == 'biblioteca') cola.addAll(nuevas);
      _guardar();
    } catch (e) {
      alError?.call('No se pudo agregar la canción: $e');
    }
    notifyListeners();
  }

  // true si la letra de esta canción la cargó la persona a mano
  bool tieneLetraManual(String ruta) => _letrasManuales.containsKey(ruta);

  // Cambia la letra de una canción en la biblioteca y en la cola
  void _ponerLetra(String ruta, List<LineaLetra> letra) {
    for (final lista in [biblioteca, cola]) {
      final i = lista.indexWhere((c) => c.ruta == ruta);
      if (i != -1) lista[i] = lista[i].conLetra(letra);
    }
  }

  // El contenido del .lrc de una canción ('' = no tiene). Sirve para ver
  // letras pegadas que todavía no tienen tiempos.
  String textoLetra(String ruta) {
    try {
      final archivo = File('${sinExtension(ruta)}.lrc');
      if (archivo.existsSync()) {
        return decodificarTexto(archivo.readAsBytesSync());
      }
    } catch (_) {}
    return '';
  }

  // Guarda la letra junto a la canción. Queda marcada como "manual" para que
  // "Recargar música" no la pise (salvo que la persona lo pida).
  Future<bool> guardarLetra(String ruta, String contenido) async {
    try {
      final destino = File('${sinExtension(ruta)}.lrc');
      await destino.writeAsString(contenido, flush: true);
      _letrasManuales[ruta] = destino.path;
      _ponerLetra(ruta, parsearLrc(contenido));
      _guardar();
      notifyListeners();
      return true;
    } catch (e) {
      alError?.call('No se pudo guardar la letra: $e');
      return false;
    }
  }

  Future<void> borrarLetra(String ruta) async {
    try {
      final archivo = File('${sinExtension(ruta)}.lrc');
      if (await archivo.exists()) await archivo.delete();
      _letrasManuales.remove(ruta);
      _ponerLetra(ruta, const []);
      _guardar();
      notifyListeners();
    } catch (e) {
      alError?.call('No se pudo borrar la letra: $e');
    }
  }

  // Vuelve a leer un archivo de la biblioteca (por ejemplo después de cambiarle
  // la portada o la letra) y actualiza lo que se ve, sin cortar la música.
  Future<void> recargarArchivo(String ruta) async {
    try {
      final nueva = (await leerEnSegundoPlano([ruta])).first;
      final iCola = cola.indexWhere((c) => c.ruta == ruta);
      if (iCola != -1) cola[iCola] = nueva;
      final iBib = biblioteca.indexWhere((c) => c.ruta == ruta);
      if (iBib != -1) biblioteca[iBib] = nueva;
    } catch (e) {
      alError?.call('No se pudo actualizar la canción: $e');
    }
    notifyListeners();
  }

  // Quita la canción de todos lados (biblioteca, favoritas, playlists, cola)
  Future<void> quitarDeBiblioteca(Cancion c) async {
    final i = cola.indexWhere((x) => x.ruta == c.ruta);
    if (i != -1) await _quitarDeCola(i);
    biblioteca.removeWhere((x) => x.ruta == c.ruta);
    favoritas.remove(c.ruta);
    reproducciones.remove(c.ruta);
    _letrasManuales.remove(c.ruta);
    for (final p in playlists) {
      p.rutas.remove(c.ruta);
    }
    _guardar();
    notifyListeners();

    // Borra la copia de la app (tu archivo original no se toca)
    try {
      for (final ruta in [c.ruta, '${sinExtension(c.ruta)}.lrc']) {
        final archivo = File(ruta);
        if (archivo.existsSync()) await archivo.delete();
      }
    } catch (_) {}
  }

  Future<void> _quitarDeCola(int indice) async {
    if (indice == actual) {
      await player.stop();
      cola.removeAt(indice);
      actual = null;
      sonando = false;
      termino = false;
      posicion = Duration.zero;
      duracion = Duration.zero;
    } else {
      cola.removeAt(indice);
      if (actual != null && indice < actual!) actual = actual! - 1;
    }
  }

  // Elegir a mano el .lrc de la canción actual
  Future<void> cargarLetraManual() async {
    final cancion = cancionActual;
    if (cancion == null) return;
    final archivo = await FilePicker.pickFile(type: FileType.any);
    if (archivo == null) return;
    try {
      final letra = parsearLrc(decodificarTexto(await archivo.readAsBytes()));
      if (letra.isEmpty) {
        alError?.call('Ese archivo no tiene tiempos como [01:23.45]');
        return;
      }
      // Se guarda una copia junto a la canción
      await guardarLetra(
          cancion.ruta, decodificarTexto(await archivo.readAsBytes()));
    } catch (e) {
      alError?.call('No se pudo leer la letra: $e');
    }
  }

  // ---------- Favoritas y playlists ----------

  void alternarFavorita(Cancion c) {
    if (!favoritas.add(c.ruta)) favoritas.remove(c.ruta);
    _guardar();
    notifyListeners();
  }

  void guardarPlaylist(Playlist p) {
    final i = playlists.indexWhere((x) => x.id == p.id);
    if (i == -1) {
      playlists.add(p);
    } else {
      playlists[i] = p;
    }
    _guardar();
    notifyListeners();
  }

  void borrarPlaylist(Playlist p) {
    playlists.removeWhere((x) => x.id == p.id);
    _guardar();
    notifyListeners();
  }

  void quitarDePlaylist(Playlist p, Cancion c) {
    p.rutas.remove(c.ruta);
    _guardar();
    notifyListeners();
  }

  // ---------- Reproducción ----------

  // Pone una lista como cola y empieza por la canción [indice]
  Future<void> reproducirLista(
      String id, List<Cancion> lista, int indice) async {
    if (lista.isEmpty) return;
    cola
      ..clear()
      ..addAll(lista);
    listaActivaId = id;
    await reproducir(indice);
  }

  Future<void> reproducir(int indice) async {
    if (_cargando) return; // evita cargar dos canciones a la vez
    _cargando = true;
    actual = indice;
    termino = false;
    posicion = Duration.zero;
    notifyListeners();
    final ruta = cola[indice].ruta;
    try {
      await player.open(Media(ruta));
      reproducciones[ruta] = (reproducciones[ruta] ?? 0) + 1;
      _guardar();
    } catch (e) {
      alError?.call('No se pudo reproducir: $e');
    } finally {
      _cargando = false;
    }
  }

  // Si no hay cola todavía, usa toda la biblioteca
  bool _asegurarCola() {
    if (cola.isNotEmpty) return true;
    if (biblioteca.isEmpty) return false;
    cola.addAll(biblioteca);
    listaActivaId = 'biblioteca';
    return true;
  }

  Future<void> playPausa() async {
    if (!_asegurarCola()) return;
    if (actual == null) {
      await reproducir(0);
      return;
    }
    if (termino) {
      await reproducir(actual!);
      return;
    }
    await player.playOrPause();
  }

  // Usados por la notificación, las llamadas y los audífonos
  Future<void> pausar() => player.pause();

  Future<void> reanudar() async {
    if (!sonando) await playPausa();
  }

  int? _siguienteIndice({bool porFin = false}) {
    final total = cola.length;
    if (total == 0) return null;
    if (aleatorio && total > 1) {
      int i;
      do {
        i = _azar.nextInt(total);
      } while (i == actual);
      return i;
    }
    final sig = (actual ?? -1) + 1;
    if (sig < total) return sig;
    if (porFin && repetir == Repetir.nada) return null;
    return 0;
  }

  Future<void> siguiente() async {
    if (!_asegurarCola()) return;
    final i = _siguienteIndice();
    if (i != null) await reproducir(i);
  }

  Future<void> anterior() async {
    if (actual == null) return;
    if (posicion > const Duration(seconds: 3)) {
      await player.seek(Duration.zero);
      return;
    }
    final total = cola.length;
    await reproducir((actual! - 1 + total) % total);
  }

  Future<void> buscar(Duration momento) {
    termino = false; // si ya había terminado, play sigue desde aquí
    return player.seek(momento);
  }

  Future<void> _alTerminar() async {
    if (actual == null) return;
    if (repetir == Repetir.una && !detenerAlTerminar) {
      await reproducir(actual!);
      return;
    }
    final sig = detenerAlTerminar ? null : _siguienteIndice(porFin: true);
    if (sig != null) {
      await reproducir(sig);
      return;
    }
    termino = true;
    sonando = false;
    notifyListeners();
  }

  // ---------- Volumen, velocidad y modos ----------

  void cambiarVolumen(double valor) {
    volumen = valor;
    player.setVolume(valor);
    // Guarda el volumen medio segundo después de que dejes de moverlo
    _temporizadorVolumen?.cancel();
    _temporizadorVolumen = Timer(const Duration(milliseconds: 500),
        () => _prefs?.setDouble('volumen', valor));
    notifyListeners();
  }

  void silenciar() {
    if (volumen > 0) {
      _volumenAntes = volumen;
      cambiarVolumen(0);
    } else {
      cambiarVolumen(_volumenAntes == 0 ? 100 : _volumenAntes);
    }
  }

  Future<void> cambiarVelocidad(double valor) async {
    velocidad = valor;
    notifyListeners();
    await player.setRate(valor);
    await _aplicarTono();
  }

  Future<void> cambiarCambioDeTono(bool valor) async {
    cambiarTono = valor;
    _prefs?.setBool('cambiarTono', valor);
    notifyListeners();
    await _aplicarTono();
  }

  // MPV: audio-pitch-correction = yes  -> el tono NO cambia con la velocidad
  //      audio-pitch-correction = no   -> el tono sube/baja con la velocidad
  Future<void> _aplicarTono() async {
    try {
      final nativo = player.platform as dynamic;
      await nativo.setProperty(
        'audio-pitch-correction',
        cambiarTono ? 'no' : 'yes',
      );
    } catch (_) {
      // Si la plataforma no lo soporta, la velocidad sigue funcionando
    }
  }

  void cambiarMostrarLetras(bool valor) {
    mostrarLetras = valor;
    _prefs?.setBool('mostrarLetras', valor);
    notifyListeners();
  }

  void cambiarAleatorio() {
    aleatorio = !aleatorio;
    notifyListeners();
  }

  void cambiarRepetir() {
    repetir = Repetir.values[(repetir.index + 1) % Repetir.values.length];
    notifyListeners();
  }

  // Apaga el motor de audio antes de cerrar la app
  Future<void> liberar() async {
    for (final aviso in _avisos) {
      await aviso.cancel();
    }
    _avisos.clear();
    await player.dispose();
  }

  @override
  void dispose() {
    for (final aviso in _avisos) {
      aviso.cancel();
    }
    player.dispose();
    super.dispose();
  }
}

// =============================================================
//  PANTALLA PRINCIPAL (portada, título, letra, controles)
// =============================================================
class PantallaPrincipal extends StatefulWidget {
  const PantallaPrincipal({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaPrincipal> createState() => _PantallaPrincipalState();
}

class _PantallaPrincipalState extends State<PantallaPrincipal> {
  double? arrastre; // valor de la barra mientras la arrastras

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    r.alError = (mensaje) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mensaje)));
    };
    // Al abrir, mira si hay versión nueva (cuando la pantalla ya existe)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) buscarActualizacion(context);
    });
  }

  void abrirMenu() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PantallaMenu(reproductor: r)),
    );
  }

  void abrirOpciones() {
    showModalBottomSheet(
      context: context,
      backgroundColor: colorFondo,
      builder: (_) => PanelOpciones(reproductor: r),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Atajos: espacio = play/pausa, Ctrl+flechas = cambiar canción
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): r.playPausa,
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            r.siguiente,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            r.anterior,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            // Se redibuja cada vez que el reproductor avisa un cambio
            child: ListenableBuilder(
              listenable: r,
              builder: (context, _) => contenido(),
            ),
          ),
        ),
      ),
    );
  }

  Widget contenido() {
    final cancion = r.cancionActual;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Column(
            children: [
              barraSuperior(cancion),
              const SizedBox(height: 16),
              Expanded(child: Center(child: portadaGrande(cancion))),
              const SizedBox(height: 20),
              Text(
                cancion?.titulo ?? 'Nada sonando',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: estiloTitulo.copyWith(fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 4),
              Text(
                cancion?.artista ??
                    (r.biblioteca.isEmpty
                        ? 'Agrega canciones desde ☰'
                        : 'Elige una canción con ☰'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, color: colorTextoSuave),
              ),
              letraYCorazon(cancion),
              barraProgreso(),
              const SizedBox(height: 8),
              controles(),
              const SizedBox(height: 16),
              barraInferior(),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ☰  Artista  ⚙
  Widget barraSuperior(Cancion? cancion) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Menú',
          icon: const Icon(Icons.menu, color: colorTexto, size: 28),
          onPressed: abrirMenu,
        ),
        Expanded(
          child: Text(
            cancion?.artista ?? 'Xly',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 20, color: colorTextoSuave),
          ),
        ),
        IconButton(
          tooltip: 'Opciones',
          icon: const Icon(Icons.settings, color: colorTextoSuave, size: 28),
          onPressed: abrirOpciones,
        ),
      ],
    );
  }

  void abrirLetra() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PantallaLetra(reproductor: r)),
    );
  }

  // La línea de letra en turquesa y el corazón de favorita a la derecha
  Widget letraYCorazon(Cancion? cancion) {
    var linea = r.lineaActual;
    var color = colorAcento;
    // Siempre hay algo que tocar para abrir la pantalla de letra
    if (linea == null && cancion != null && r.mostrarLetras) {
      if (cancion.letra.isEmpty) {
        linea = '♪ Toca para ver o añadir letra';
        color = colorTextoSuave;
      } else {
        linea = '♪'; // parte sin cantar
      }
    }
    final favorita = cancion != null && r.esFavorita(cancion);
    return SizedBox(
      height: 56,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 52),
            child: InkWell(
              onTap: cancion == null ? null : abrirLetra,
              borderRadius: BorderRadius.circular(8),
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: linea == null
                      ? const SizedBox.shrink(key: ValueKey('sin-letra'))
                      : Text(
                          linea,
                          key: ValueKey(linea),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: color),
                        ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: BotonRedondo(
              icono: favorita ? Icons.favorite : Icons.favorite_border,
              tamano: 40,
              tooltip: favorita ? 'Quitar de favoritas' : 'Agregar a favoritas',
              color: favorita ? colorFavorito : colorTextoSuave,
              onTap: cancion == null ? null : () => r.alternarFavorita(cancion),
            ),
          ),
        ],
      ),
    );
  }

  // Franja de color con la portada cuadrada en el centro
  Widget portadaGrande(Cancion? cancion) {
    return LayoutBuilder(
      builder: (context, limites) {
        final lado = min(limites.maxHeight, 260.0);
        return Container(
          width: double.infinity,
          height: lado,
          color: colorMarco,
          alignment: Alignment.center,
          child: SizedBox.square(
            dimension: lado,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: cancion?.portada != null
                  ? Image.memory(
                      cancion!.portada!,
                      fit: BoxFit.cover,
                      cacheWidth: 600, // la reduce para no gastar memoria
                      gaplessPlayback: true, // sin parpadeo al cambiar
                    )
                  : Container(
                      color: colorBoton,
                      child: Icon(
                        Icons.music_note,
                        size: lado * 0.4,
                        color: colorTextoSuave,
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget barraProgreso() {
    final maximo = r.duracion.inMilliseconds.toDouble();
    final tope = maximo > 0 ? maximo : 1.0;
    final valor = (arrastre ?? r.posicion.inMilliseconds.toDouble())
        .clamp(0.0, tope)
        .toDouble();

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 10,
            activeTrackColor: colorAcento,
            inactiveTrackColor: colorBoton,
            thumbColor: const Color(0xFFDCD3CE),
            overlayColor: colorAcento.withValues(alpha: 0.15),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
            trackShape: const RoundedRectSliderTrackShape(),
          ),
          child: Slider(
            value: valor,
            max: tope,
            onChanged: r.actual == null
                ? null
                : (v) => setState(() => arrastre = v),
            onChangeEnd: (v) async {
              await r.buscar(Duration(milliseconds: v.round()));
              if (mounted) setState(() => arrastre = null);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formato(Duration(milliseconds: valor.round())),
                style: const TextStyle(color: colorTextoSuave, fontSize: 13),
              ),
              Text(
                formato(r.duracion),
                style: const TextStyle(color: colorTextoSuave, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // 🔀  ⏮  ▶  ⏭  🔁
  Widget controles() {
    final hayCanciones = r.biblioteca.isNotEmpty;
    final textoRepetir = switch (r.repetir) {
      Repetir.nada => 'Repetir: no',
      Repetir.todas => 'Repetir: toda la lista',
      Repetir.una => 'Repetir: esta canción',
    };

    // FittedBox encoge la fila si el celular es angosto
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BotonRedondo(
          icono: Icons.shuffle,
          tamano: 44,
          tooltip: r.aleatorio ? 'Aleatorio: sí' : 'Aleatorio: no',
          color: r.aleatorio ? colorDurazno : colorTextoSuave,
          onTap: r.cambiarAleatorio,
        ),
        const SizedBox(width: 8),
        BotonRedondo(
          icono: Icons.skip_previous_rounded,
          tamano: 64,
          tooltip: 'Anterior',
          onTap: r.actual == null ? null : r.anterior,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: r.sonando ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tamano: 92,
          fondo: colorDurazno,
          color: colorFondo,
          onTap: hayCanciones ? r.playPausa : null,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: Icons.skip_next_rounded,
          tamano: 64,
          tooltip: 'Siguiente',
          onTap: hayCanciones ? r.siguiente : null,
        ),
        const SizedBox(width: 8),
        BotonRedondo(
          icono: r.repetir == Repetir.una ? Icons.repeat_one : Icons.repeat,
          tamano: 44,
          tooltip: textoRepetir,
          color: r.repetir == Repetir.nada ? colorTextoSuave : colorDurazno,
          onTap: r.cambiarRepetir,
        ),
      ],
      ),
    );
  }

  // Botón "1x" que abre un menú con las velocidades
  Widget botonVelocidad() {
    final cambiada = r.velocidad != 1.0;
    return PopupMenuButton<double>(
      tooltip: 'Velocidad de reproducción',
      color: colorBoton,
      padding: EdgeInsets.zero,
      onSelected: r.cambiarVelocidad,
      itemBuilder: (context) => [
        for (final v in velocidades)
          PopupMenuItem<double>(
            value: v,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: v == r.velocidad
                      ? const Icon(Icons.check, size: 18, color: colorDurazno)
                      : null,
                ),
                Text(
                  formatoVelocidad(v),
                  style: TextStyle(
                    color: v == r.velocidad ? colorDurazno : colorTexto,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: colorBoton,
          shape: BoxShape.circle,
        ),
        child: Text(
          formatoVelocidad(r.velocidad),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: cambiada ? colorDurazno : colorTextoSuave,
          ),
        ),
      ),
    );
  }

  // [1x]  🔊 ──────────── 100%
  Widget barraInferior() {
    return Row(
      children: [
        botonVelocidad(),
        const SizedBox(width: 4),
        IconButton(
          tooltip: r.volumen == 0 ? 'Quitar silencio' : 'Silenciar',
          icon: Icon(
            r.volumen == 0
                ? Icons.volume_off
                : r.volumen < 50
                    ? Icons.volume_down
                    : Icons.volume_up,
            color: colorTextoSuave,
          ),
          onPressed: r.silenciar,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: const Color(0xFFA89990),
              inactiveTrackColor: colorBoton,
              thumbColor: const Color(0xFFDCD3CE),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: r.volumen,
              max: 100,
              onChanged: r.cambiarVolumen,
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${r.volumen.round()}%',
            style: const TextStyle(color: colorTextoSuave, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

// Botón circular reutilizable (los de los controles)
class BotonRedondo extends StatelessWidget {
  const BotonRedondo({
    super.key,
    required this.icono,
    required this.tamano,
    required this.onTap,
    this.color = colorTexto,
    this.fondo = colorBoton,
    this.tooltip,
  });

  final IconData icono;
  final double tamano;
  final VoidCallback? onTap; // null = desactivado
  final Color color;
  final Color fondo;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final boton = Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: fondo,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: tamano,
            child: Icon(icono, color: color, size: tamano * 0.5),
          ),
        ),
      ),
    );
    return tooltip == null ? boton : Tooltip(message: tooltip!, child: boton);
  }
}

// Botón ovalado con texto (Config, Salir, editar, borrar)
class BotonPildora extends StatelessWidget {
  const BotonPildora({
    super.key,
    required this.texto,
    required this.onTap,
    this.icono,
    this.color = colorTexto,
    this.fondo = colorBoton,
    this.compacto = false,
  });

  final String texto;
  final VoidCallback onTap;
  final IconData? icono;
  final Color color;
  final Color fondo;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fondo,
      borderRadius: BorderRadius.circular(compacto ? 14 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compacto ? 12 : 16,
            vertical: compacto ? 6 : 10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icono != null) ...[
                Icon(icono, size: 18, color: color),
                const SizedBox(width: 6),
              ],
              Text(
                texto,
                style: TextStyle(
                  color: color,
                  fontSize: compacto ? 13 : 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================
//  OPCIONES (se abre con el botón ⚙ o con "Config" del menú)
// =============================================================
class PanelOpciones extends StatelessWidget {
  const PanelOpciones({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return SafeArea(
      child: ListenableBuilder(
        listenable: r,
        builder: (context, _) {
          final cancion = r.cancionActual;
          final tieneLetra = cancion != null && cancion.letra.isNotEmpty;
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Opciones',
                      style: estiloTitulo.copyWith(fontSize: 14),
                    ),
                  ),
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: const Text('Mostrar letras',
                      style: TextStyle(color: colorTexto)),
                  subtitle: const Text(
                    'Muestra la línea actual del archivo .lrc',
                    style: TextStyle(color: colorTextoSuave),
                  ),
                  value: r.mostrarLetras,
                  onChanged: r.cambiarMostrarLetras,
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: const Text('Cambiar tono con la velocidad',
                      style: TextStyle(color: colorTexto)),
                  subtitle: Text(
                    r.cambiarTono
                        ? 'Activado: más rápido = más agudo'
                        : 'Desactivado: el tono se mantiene',
                    style: const TextStyle(color: colorTextoSuave),
                  ),
                  value: r.cambiarTono,
                  onChanged: r.cambiarCambioDeTono,
                ),
                const InterruptorAvisos(),
                const InterruptorElegir(),
                ListTile(
                  leading: const Icon(Icons.refresh, color: colorTextoSuave),
                  title: const Text('Recargar música (experimental)',
                      style: TextStyle(color: colorTexto)),
                  subtitle: const Text(
                    'Arregla letras, portadas y nombres de canciones antiguas',
                    style: TextStyle(color: colorTextoSuave),
                  ),
                  onTap: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.push(MaterialPageRoute(
                      builder: (_) => PantallaRecargar(reproductor: r),
                    ));
                  },
                ),
                if (cancion != null)
                  ListTile(
                    leading: const Icon(Icons.refresh, color: colorTextoSuave),
                    title: const Text('Recargar esta canción',
                        style: TextStyle(color: colorTexto)),
                    subtitle: Text(
                      cancion.titulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: colorTextoSuave),
                    ),
                    onTap: () {
                      final nav = Navigator.of(context);
                      nav.pop();
                      nav.push(MaterialPageRoute(
                        builder: (_) => PantallaRecargar(
                          reproductor: r,
                          seleccionInicial: {cancion.ruta},
                        ),
                      ));
                    },
                  ),
                ListTile(
                  enabled: cancion != null,
                  leading: const Icon(Icons.lyrics_outlined,
                      color: colorTextoSuave),
                  title: const Text('Cargar letra (.lrc)',
                      style: TextStyle(color: colorTexto)),
                  subtitle: Text(
                    cancion == null
                        ? 'Primero elige una canción'
                        : tieneLetra
                            ? 'Esta canción ya tiene letra. Toca para reemplazarla'
                            : 'Se busca un .lrc con el mismo nombre del audio',
                    style: const TextStyle(color: colorTextoSuave),
                  ),
                  onTap: cancion == null ? null : r.cargarLetraManual,
                ),
                ListTile(
                  leading:
                      const Icon(Icons.system_update, color: colorTextoSuave),
                  title: const Text('Buscar actualizaciones',
                      style: TextStyle(color: colorTexto)),
                  onTap: () =>
                      buscarActualizacion(context, avisarSiempre: true),
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined,
                      color: colorTextoSuave),
                  title: const Text('Licencias',
                      style: TextStyle(color: colorTexto)),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Xly',
                  ),
                ),
                // Versión instalada (sale de pubspec.yaml)
                FutureBuilder<PackageInfo>(
                  future: PackageInfo.fromPlatform(),
                  builder: (context, datos) => Text(
                    'Xly ${datos.data?.version ?? ''}',
                    style: const TextStyle(color: colorAcento, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          );
        },
      ),
    );
  }
}

// =============================================================
//  MENÚ DE LA BIBLIOTECA (se abre con el botón ☰)
// =============================================================

// Cuadrito de 2x2 portadas (o una sola si hay menos de 4 canciones)
class Mosaico extends StatelessWidget {
  const Mosaico({super.key, required this.canciones, this.tamano = 56});

  final List<Cancion> canciones;
  final double tamano;

  Widget _imagen(Cancion? c, double lado, int cache) {
    if (c?.portada != null) {
      return Image.memory(
        c!.portada!,
        width: lado,
        height: lado,
        fit: BoxFit.cover,
        cacheWidth: cache,
        gaplessPlayback: true,
      );
    }
    return Container(
      width: lado,
      height: lado,
      color: colorMarco,
      child: c == null
          ? null
          : Icon(Icons.music_note, size: lado * 0.45, color: colorTextoSuave),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mitad = tamano / 2;
    final Widget contenido;
    if (canciones.length < 4) {
      contenido =
          _imagen(canciones.isEmpty ? null : canciones.first, tamano, 128);
    } else {
      contenido = Column(
        children: [
          Row(children: [
            _imagen(canciones[0], mitad, 64),
            _imagen(canciones[1], mitad, 64),
          ]),
          Row(children: [
            _imagen(canciones[2], mitad, 64),
            _imagen(canciones[3], mitad, 64),
          ]),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(dimension: tamano, child: contenido),
    );
  }
}

// Fila grande y redondeada del menú
class TarjetaLista extends StatelessWidget {
  const TarjetaLista({
    super.key,
    required this.titulo,
    required this.subtitulo,
    required this.mosaico,
    required this.onTap,
    this.activa = false,
    this.acciones = const [],
  });

  final String titulo;
  final String subtitulo;
  final List<Cancion> mosaico;
  final VoidCallback onTap;
  final bool activa; // borde durazno = es la lista que está sonando
  final List<Widget> acciones;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colorBoton,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: activa
              ? const BorderSide(color: colorDurazno, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Mosaico(canciones: mosaico),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: colorTexto,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, color: colorTextoSuave),
                      ),
                    ],
                  ),
                ),
                ...acciones,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PantallaMenu extends StatelessWidget {
  const PantallaMenu({super.key, required this.reproductor});

  final Reproductor reproductor;

  void _abrir(BuildContext context, Widget pantalla) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => pantalla));
  }

  Future<void> _confirmarBorrar(BuildContext context, Playlist p) async {
    final borrar = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('¿Borrar "${p.nombre}"?',
            style: const TextStyle(color: colorTexto)),
        content: const Text(
          'Las canciones no se borran, solo la playlist.',
          style: TextStyle(color: colorTextoSuave),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child:
                const Text('Borrar', style: TextStyle(color: colorFavorito)),
          ),
        ],
      ),
    );
    if (borrar == true) reproductor.borrarPlaylist(p);
  }

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final artistas = r.artistas;
        final favoritas = r.favoritasLista;
        final masEscuchadas = r.masEscuchadas;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Column(
                    children: [
                      // <  MENU            Config  Salir
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Volver',
                            icon: const Icon(Icons.arrow_back_ios_new,
                                color: colorTexto),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Text(
                            'MENU',
                            style: estiloTitulo.copyWith(fontSize: 16),
                          ),
                          const Spacer(),
                          BotonPildora(
                            texto: 'Config',
                            icono: Icons.settings,
                            onTap: () => showModalBottomSheet(
                              context: context,
                              backgroundColor: colorFondo,
                              builder: (_) => PanelOpciones(reproductor: r),
                            ),
                          ),
                          const SizedBox(width: 8),
                          BotonPildora(
                            texto: 'Salir',
                            color: colorFavorito,
                            onTap: () => salirDeVerdad(r),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView(
                          children: [
                            TarjetaLista(
                              titulo: 'Toda la biblioteca',
                              subtitulo: r.leyendoArchivos
                                  ? (r.avanceAgregar.isEmpty
                                      ? 'Leyendo canciones...'
                                      : r.avanceAgregar)
                                  : textoCanciones(r.biblioteca.length),
                              mosaico: r.biblioteca,
                              activa: r.listaActivaId == 'biblioteca',
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'biblioteca',
                                  titulo: 'Toda la biblioteca',
                                  obtener: () => r.biblioteca,
                                  agregar: true,
                                  alQuitar: r.quitarDeBiblioteca,
                                  textoQuitar: 'Quitar de la biblioteca',
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Favoritas',
                              subtitulo: textoCanciones(favoritas.length),
                              mosaico: favoritas,
                              activa: r.listaActivaId == 'favoritas',
                              acciones: const [
                                Padding(
                                  padding: EdgeInsets.only(right: 8),
                                  child: Icon(Icons.favorite,
                                      color: colorFavorito),
                                ),
                              ],
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'favoritas',
                                  titulo: 'Favoritas',
                                  obtener: () => r.favoritasLista,
                                  alQuitar: r.alternarFavorita,
                                  textoQuitar: 'Quitar de favoritas',
                                  mensajeVacio:
                                      'Toca el corazón en el reproductor para guardar canciones aquí',
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Más escuchadas',
                              subtitulo: textoCanciones(masEscuchadas.length),
                              mosaico: masEscuchadas,
                              activa: r.listaActivaId == 'masescuchadas',
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'masescuchadas',
                                  titulo: 'Más escuchadas',
                                  obtener: () => r.masEscuchadas,
                                  mensajeVacio:
                                      'Aquí aparecerán las canciones que más reproduzcas',
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Artistas',
                              subtitulo:
                                  '${artistas.length} artistas · ${r.totalAlbumes} álbumes',
                              mosaico: [
                                for (final lista in artistas.values)
                                  lista.first,
                              ].take(4).toList(),
                              activa: (r.listaActivaId ?? '')
                                  .startsWith('artista:'),
                              onTap: () => _abrir(
                                context,
                                PantallaArtistas(reproductor: r),
                              ),
                            ),
                            for (final p in r.playlists)
                              TarjetaLista(
                                titulo: p.nombre,
                                subtitulo: p.descripcion.isEmpty
                                    ? textoCanciones(r.cancionesDe(p).length)
                                    : '${textoCanciones(r.cancionesDe(p).length)} · ${p.descripcion}',
                                mosaico: r.cancionesDe(p),
                                activa: r.listaActivaId == 'playlist:${p.id}',
                                acciones: [
                                  BotonPildora(
                                    texto: 'editar',
                                    compacto: true,
                                    fondo: colorFondo,
                                    onTap: () => _abrir(
                                      context,
                                      PantallaEditarPlaylist(
                                        reproductor: r,
                                        playlist: p,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  BotonPildora(
                                    texto: 'borrar',
                                    compacto: true,
                                    fondo: colorFondo,
                                    color: colorFavorito,
                                    onTap: () => _confirmarBorrar(context, p),
                                  ),
                                ],
                                onTap: () => _abrir(
                                  context,
                                  PantallaLista(
                                    reproductor: r,
                                    id: 'playlist:${p.id}',
                                    titulo: p.nombre,
                                    obtener: () => r.cancionesDe(p),
                                    alQuitar: (c) => r.quitarDePlaylist(p, c),
                                    textoQuitar: 'Quitar de la playlist',
                                    mensajeVacio:
                                        'Playlist vacía. Usa "editar" para agregar canciones',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 52,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: colorDurazno,
                                  foregroundColor: colorFondo,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                onPressed: () => _abrir(
                                  context,
                                  PantallaEditarPlaylist(reproductor: r),
                                ),
                                child: const Text(
                                  '+ Nueva playlist',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 1,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: colorBoton,
                                  foregroundColor: colorAcento,
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                onPressed: () => _abrir(
                                  context,
                                  PantallaDescargar(reproductor: r),
                                ),
                                child: const Text(
                                  'Descargar',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// =============================================================
//  LISTA DE CANCIONES (la usan biblioteca, favoritas, playlists...)
// =============================================================
class PantallaLista extends StatelessWidget {
  const PantallaLista({
    super.key,
    required this.reproductor,
    required this.id,
    required this.titulo,
    required this.obtener,
    this.agregar = false,
    this.alQuitar,
    this.textoQuitar = 'Quitar',
    this.mensajeVacio = 'No hay canciones todavía',
  });

  final Reproductor reproductor;
  final String id; // identifica la lista (para resaltarla en el menú)
  final String titulo;
  final List<Cancion> Function() obtener;
  final bool agregar; // muestra el botón + para agregar archivos
  final void Function(Cancion)? alQuitar; // null = sin botón de quitar
  final String textoQuitar;
  final String mensajeVacio;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final lista = obtener();
        return Scaffold(
          appBar: AppBar(
            backgroundColor: colorFondo,
            title: Text('$titulo (${lista.length})'),
            actions: [
              if (agregar)
                r.leyendoArchivos
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorAcento,
                          ),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Agregar canciones',
                        icon: const Icon(Icons.add, color: colorAcento),
                        onPressed: () => mostrarAgregar(context, r),
                      ),
              const SizedBox(width: 8),
            ],
          ),
          body: lista.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.library_music,
                            size: 64, color: colorTextoSuave),
                        const SizedBox(height: 12),
                        Text(
                          mensajeVacio,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: colorTextoSuave),
                        ),
                        if (agregar) ...[
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: colorDurazno,
                              foregroundColor: colorFondo,
                            ),
                            onPressed: () => mostrarAgregar(context, r),
                            icon: const Icon(Icons.add),
                            label: const Text('Agregar canciones'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: lista.length,
                  itemBuilder: (context, i) {
                    final c = lista[i];
                    final elegida = c.ruta == r.cancionActual?.ruta;
                    return ListTile(
                      leading: Miniatura(cancion: c),
                      title: Text(
                        c.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: elegida ? colorAcento : colorTexto,
                          fontWeight:
                              elegida ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        c.artista,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: colorTextoSuave),
                      ),
                      selected: elegida,
                      selectedTileColor: colorBoton,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (c.letra.isNotEmpty)
                            const Padding(
                              padding: EdgeInsets.only(right: 4),
                              child: Icon(Icons.lyrics_outlined,
                                  size: 18, color: colorTextoSuave),
                            ),
                          if (elegida && r.sonando)
                            const Icon(Icons.graphic_eq, color: colorAcento),
                          if (alQuitar != null)
                            IconButton(
                              tooltip: textoQuitar,
                              icon: const Icon(Icons.close,
                                  color: colorTextoSuave),
                              onPressed: () => alQuitar!(c),
                            ),
                        ],
                      ),
                      onTap: () {
                        // Esta lista pasa a ser la cola y volvemos al reproductor
                        r.reproducirLista(id, lista, i);
                        Navigator.of(context).popUntil((ruta) => ruta.isFirst);
                      },
                    );
                  },
                ),
        );
      },
    );
  }
}

// Lista de artistas; al tocar uno se ven sus canciones
class PantallaArtistas extends StatelessWidget {
  const PantallaArtistas({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final artistas = r.artistas;
        final nombres = artistas.keys.toList();
        return Scaffold(
          appBar: AppBar(
            backgroundColor: colorFondo,
            title: Text('Artistas (${nombres.length})'),
          ),
          body: nombres.isEmpty
              ? const Center(
                  child: Text(
                    'Agrega canciones para ver tus artistas',
                    style: TextStyle(color: colorTextoSuave),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: nombres.length,
                  itemBuilder: (context, i) {
                    final nombre = nombres[i];
                    final canciones = artistas[nombre]!;
                    return TarjetaLista(
                      titulo: nombre,
                      subtitulo: textoCanciones(canciones.length),
                      mosaico: canciones,
                      activa: r.listaActivaId == 'artista:$nombre',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PantallaLista(
                            reproductor: r,
                            id: 'artista:$nombre',
                            titulo: nombre,
                            obtener: () => r.artistas[nombre] ?? const [],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

// =============================================================
//  CREAR / EDITAR PLAYLIST (nombre, descripción y canciones)
// =============================================================
class PantallaEditarPlaylist extends StatefulWidget {
  const PantallaEditarPlaylist({
    super.key,
    required this.reproductor,
    this.playlist, // null = crear una nueva
  });

  final Reproductor reproductor;
  final Playlist? playlist;

  @override
  State<PantallaEditarPlaylist> createState() =>
      _PantallaEditarPlaylistState();
}

class _PantallaEditarPlaylistState extends State<PantallaEditarPlaylist> {
  late final TextEditingController nombre =
      TextEditingController(text: widget.playlist?.nombre ?? '');
  late final TextEditingController descripcion =
      TextEditingController(text: widget.playlist?.descripcion ?? '');
  late final Set<String> seleccion =
      <String>{...?widget.playlist?.rutas}; // rutas marcadas
  String filtro = '';

  @override
  void dispose() {
    nombre.dispose();
    descripcion.dispose();
    super.dispose();
  }

  InputDecoration decoracion(String etiqueta) {
    return InputDecoration(
      labelText: etiqueta,
      labelStyle: const TextStyle(color: colorTextoSuave),
      filled: true,
      fillColor: colorBoton,
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    );
  }

  void guardar() {
    final nombreFinal = nombre.text.trim();
    if (nombreFinal.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ponle un nombre a la playlist')),
      );
      return;
    }
    // Las que ya estaban conservan su orden; las nuevas van al final
    final previas = widget.playlist?.rutas ?? <String>[];
    final orden = [
      ...previas.where(seleccion.contains),
      ...seleccion.where((ruta) => !previas.contains(ruta)),
    ];
    widget.reproductor.guardarPlaylist(Playlist(
      id: widget.playlist?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      nombre: nombreFinal,
      descripcion: descripcion.text.trim(),
      rutas: orden,
    ));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final biblioteca = widget.reproductor.biblioteca;
    final texto = filtro.trim().toLowerCase();
    final visibles = texto.isEmpty
        ? biblioteca
        : biblioteca
            .where((c) =>
                c.titulo.toLowerCase().contains(texto) ||
                c.artista.toLowerCase().contains(texto))
            .toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorFondo,
        title: Text(
            widget.playlist == null ? 'Nueva playlist' : 'Editar playlist'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                TextField(
                  controller: nombre,
                  style: const TextStyle(color: colorTexto),
                  decoration: decoracion('Nombre'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descripcion,
                  style: const TextStyle(color: colorTexto),
                  decoration: decoracion('Descripción (opcional)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  style: const TextStyle(color: colorTexto),
                  decoration: decoracion('Buscar canción').copyWith(
                    prefixIcon:
                        const Icon(Icons.search, color: colorTextoSuave),
                  ),
                  onChanged: (v) => setState(() => filtro = v),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${seleccion.length} seleccionadas',
                style: const TextStyle(color: colorTextoSuave, fontSize: 13),
              ),
            ),
          ),
          Expanded(
            child: biblioteca.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Primero agrega canciones a la biblioteca para poder elegirlas',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colorTextoSuave),
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: visibles.length,
                    itemBuilder: (context, i) {
                      final c = visibles[i];
                      return CheckboxListTile(
                        value: seleccion.contains(c.ruta),
                        activeColor: colorAcento,
                        checkColor: colorFondo,
                        secondary: Miniatura(cancion: c),
                        title: Text(
                          c.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: colorTexto),
                        ),
                        subtitle: Text(
                          c.artista,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: colorTextoSuave),
                        ),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            seleccion.add(c.ruta);
                          } else {
                            seleccion.remove(c.ruta);
                          }
                        }),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: colorDurazno,
                  foregroundColor: colorFondo,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: guardar,
                child: const Text(
                  'Guardar',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Portada pequeñita para la lista
class Miniatura extends StatelessWidget {
  const Miniatura({super.key, required this.cancion});

  final Cancion cancion;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox.square(
        dimension: 48,
        child: cancion.portada != null
            ? Image.memory(
                cancion.portada!,
                fit: BoxFit.cover,
                cacheWidth: 96,
                gaplessPlayback: true,
              )
            : Container(
                color: colorBoton,
                child: const Icon(Icons.music_note, color: colorTextoSuave),
              ),
      ),
    );
  }
}