import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'busqueda.dart';
import 'tolerante.dart';
import 'coincidencia.dart';
import 'catalogo.dart';
import 'etiquetas.dart';
import 'letras.dart';
import 'main.dart';
import 'motor_descargas.dart';
import 'playlists_externas.dart';

// =============================================================
//  GESTOR DE DESCARGAS
//  Guarda una cola de descargas que NO depende de la pantalla:
//  puedes salir de "Descargar", bloquear el teléfono o abrir otra
//  app y siguen bajando (un servicio en primer plano lo permite).
//  Las notificaciones se pueden desactivar en Opciones.
// =============================================================

// Misma clave que usa la pantalla Descargar y Opciones
const claveAvisarDescargas = 'descargaAvisar';
// "Elegir antes de descargar" (se activa o desactiva en Opciones)
const claveElegirAntes = 'descargaElegir';
const _claveSimultaneas = 'descargasSimultaneas';
const maximoSimultaneas = 5;

enum EstadoDescarga {
  enCola,
  buscando,
  eligiendo, // esperando a que la persona escoja una de las opciones
  descargando,
  procesando,
  lista,
  fallo,
  cancelada,
  omitida, // la canción ya estaba en la biblioteca: no se descargó
}

// Qué recargar en una tanda de canciones (función "Recargar música")
class OpcionesRecarga {
  const OpcionesRecarga({
    required this.canciones,
    required this.letra,
    required this.portada,
    required this.datos,
    required this.audio,
    required this.reemplazarLetrasManuales,
    this.invertir = false,
  });

  final List<Cancion> canciones;
  final bool letra;
  final bool portada;
  final bool datos; // nombre, artista y álbum
  final bool audio; // volver a bajar el audio y reemplazar el archivo
  final bool reemplazarLetrasManuales;
  final bool invertir; // están como "Canción - Artista": darles la vuelta
}

// Una canción que parece tener el nombre y el artista al revés
typedef Invertible = ({
  String ruta,
  String tituloAntes,
  String artistaAntes,
  String titulo,
  String artista,
});

// Una de las opciones que se muestran antes de descargar.
// Viene del catálogo (pista) o, si ahí no hay, de YouTube (video).
class OpcionDescarga {
  const OpcionDescarga.catalogo(PistaCatalogo this.pista) : video = null;
  const OpcionDescarga.youtube(InfoDescarga this.video) : pista = null;

  final PistaCatalogo? pista;
  final InfoDescarga? video;

  String get titulo => pista?.titulo ?? limpiarTitulo(video!.titulo);
  String get artista => pista?.artistasJuntos ?? limpiarArtista(video!.canal);
  String? get portadaUrl => pista?.portadaUrl ?? video?.miniatura;
  int get duracion => pista?.duracion ?? video!.duracion;
  // Álbum si es del catálogo; si no, se avisa que es un video
  String get detalle => pista?.album ?? 'Video de YouTube';
}

// Una canción a la que hay que cambiarle el audio por otra versión
// (cuando la persona elige otra opción de una canción "dudosa")
class ReemplazoAudio {
  ReemplazoAudio({required this.ruta, required this.url, this.pista});

  final String ruta; // el archivo que se reemplaza
  final String url; // el video elegido
  final PistaCatalogo? pista; // para volver a poner nombre, álbum y portada
}

// Una playlist de Spotify / YouTube Music que se está importando.
// Cada canción es una tarea normal de la cola (5 a la vez como máximo).
class Importacion {
  Importacion({
    required this.id,
    required this.nombre,
    required this.fuente,
    required this.playlist,
    required this.reproductor,
    required this.total,
  }) : porIndice = List<String?>.filled(total, null);

  final String id;
  final String nombre;
  final FuentePlaylist fuente;
  final Playlist playlist; // la playlist que se crea desde el principio
  final Reproductor reproductor;
  final int total; // canciones que tiene la lista original
  final List<String?> porIndice; // ruta de cada canción según su lugar en la lista
  final List<TareaDescarga> tareas = [];
  final List<String> descargadas = []; // archivos nuevos que bajó esta importación
  int yaExistian = 0; // ya estaban en la biblioteca (se añaden a la playlist sin bajarlas)
  int repetidas = 0; // repetidas dentro de la propia lista
  bool cancelada = false;
  bool decidida = false; // ya eligió qué hacer después de cancelar
  bool notificada = false;
  bool preguntadaDudosas = false;

  bool get terminada => tareas.every((t) => !t.activa);
  int get listas => tareas.where((t) => t.estado == EstadoDescarga.lista).length;
  int get omitidas => tareas.where((t) => t.estado == EstadoDescarga.omitida).length;
  int get falladas => tareas.where((t) => t.conError).length;
  int get canceladas =>
      tareas.where((t) => t.estado == EstadoDescarga.cancelada).length;
  int get yaEstaban => yaExistian + omitidas;
  // Cuántas canciones tiene ya la playlist (las bajadas y las que ya estaban)
  int get enPlaylist => porIndice.whereType<String>().length;
  int get dudosas => tareas
      .where((t) => t.dudosa && !t.revisada && t.estado == EstadoDescarga.lista)
      .length;
  // Cuántas ya no esperan nada (bajadas, omitidas, fallidas o canceladas)
  int get avanzadas =>
      yaExistian + repetidas + tareas.where((t) => !t.activa).length;
  double get avance => total == 0 ? 1 : (avanzadas / total).clamp(0.0, 1.0);
}

class TareaDescarga {
  TareaDescarga({
    required this.id,
    required this.texto,
    required this.reproductor,
    this.formato = 'mp3',
    this.conLetra = true,
    this.recarga,
    this.importacion,
    this.indiceImportacion = 0,
    this.partesFijas,
    this.duracionRef = 0,
    this.reemplazo,
    String? titulo,
  }) : titulo = titulo ?? texto;

  final String id;
  final String texto; // lo que escribió la persona (enlace o "artista - canción")
  final String formato; // mp3, ogg o flac
  final bool conLetra;
  final Reproductor reproductor;
  final OpcionesRecarga? recarga; // si no es null, es una tanda de "Recargar música"
  final Importacion? importacion; // si viene de una playlist importada
  final int indiceImportacion; // su lugar en la playlist original
  final ({String artista, String cancion})? partesFijas; // artista y canción ya conocidos
  final int duracionRef; // duración conocida (segundos) cuando el catálogo no la da
  final ReemplazoAudio? reemplazo; // si no es null, solo se cambia el audio

  EstadoDescarga estado = EstadoDescarga.enCola;
  String titulo; // lo que se muestra (se corrige al saber la canción real)
  String mensaje = 'En cola';
  double progreso = 0; // 0 a 100
  bool cancelarPedido = false;
  List<OpcionDescarga> opciones = const []; // para elegir antes de descargar
  // Ya tienes una parecida: se espera a que la persona decida
  ({Cancion cancion, int porcentaje})? parecida;
  final Set<String> permitidas = {}; // rutas que dijo que son otra canción
  Huella? huellaEnCurso; // para no bajar la misma dos veces a la vez
  OpcionDescarga? elegida;
  String? idProceso; // id del yt-dlp que está corriendo ahora (para cancelarlo)

  // "Dudosa": no estoy seguro de que sea la versión correcta. Se guardan las
  // mejores alternativas para que la persona elija otra al terminar.
  bool dudosa = false;
  bool revisada = false;
  List<ResultadoElegido> alternativas = const [];
  String? rutaFinal; // dónde quedó el archivo
  InfoDescarga? descargada; // el video que se bajó (para compararlo al revisar)
  PistaCatalogo? pistaCatalogo;

  bool get activa =>
      estado == EstadoDescarga.enCola ||
      estado == EstadoDescarga.buscando ||
      estado == EstadoDescarga.eligiendo ||
      estado == EstadoDescarga.descargando ||
      estado == EstadoDescarga.procesando;

  bool get sePuedeCancelar =>
      estado == EstadoDescarga.enCola ||
      estado == EstadoDescarga.buscando ||
      estado == EstadoDescarga.eligiendo ||
      estado == EstadoDescarga.descargando;

  bool get conError => estado == EstadoDescarga.fallo;
}

// Qué hacer con una importación cancelada
enum DecisionImportacion {
  dejar, // se queda la playlist con lo que alcanzó a bajar
  borrarPlaylist, // se borra la playlist; las canciones bajadas quedan en la biblioteca
  borrarTodo, // se borra la playlist y las canciones que bajó esta importación
}

class _Cancelada implements Exception {}

class GestorDescargas extends ChangeNotifier {
  GestorDescargas._();
  static final GestorDescargas instancia = GestorDescargas._();

  final MotorDescargas _motor = MotorDescargas.instancia;
  final List<TareaDescarga> tareas = [];
  final List<Importacion> importaciones = [];
  // Canciones dudosas que todavía no se revisaron (de cualquier descarga)
  final List<TareaDescarga> dudosas = [];

  // Canciones que la recarga cree que están al revés
  final List<Invertible> invertibles = [];

  // Escribe el orden correcto y vuelve a buscar letra y portada
  Future<void> aplicarInversion(
      Reproductor r, List<Invertible> elegidas) async {
    invertibles.clear();
    notifyListeners();
    final cambiadas = <String>{};
    for (final i in elegidas) {
      if (await escribirEtiquetasAparte(i.ruta,
          titulo: i.titulo, artista: i.artista)) {
        await r.recargarArchivo(i.ruta);
        r.revisarRepetidas(i.ruta);
        cambiadas.add(i.ruta);
      }
    }
    final canciones =
        r.biblioteca.where((c) => cambiadas.contains(c.ruta)).toList();
    if (canciones.isEmpty) return;
    encolarRecarga(
      reproductor: r,
      opciones: OpcionesRecarga(
        canciones: canciones,
        letra: true,
        portada: true,
        datos: false,
        audio: false,
        reemplazarLetrasManuales: false,
      ),
    );
  }

  // Cuántas descargas corren a la vez (1 a 5, se elige en la pantalla Descargar)
  int limite = 3;
  bool _limiteCargado = false;
  int _ejecutando = 0;

  bool _servicioActivo = false;
  int _contador = 0;
  String _ultimaFirmaServicio = '';
  // Nombres de archivo ya elegidos por descargas en curso (para no pisarse)
  final Set<String> _nombresReservados = {};

  bool get hayActivas => tareas.any((t) => t.activa);

  // ---------- pedir y cancelar ----------

  TareaDescarga encolar({
    required String texto,
    required String formato,
    required bool conLetra,
    required Reproductor reproductor,
    String? titulo,
    Importacion? importacion,
    int indice = 0,
    ({String artista, String cancion})? partesFijas,
    int duracionRef = 0,
    Set<String> permitidas = const {},
  }) {
    final tarea = TareaDescarga(
      id: '${DateTime.now().millisecondsSinceEpoch}_${_contador++}',
      texto: texto,
      titulo: titulo,
      formato: formato,
      conLetra: conLetra,
      reproductor: reproductor,
      importacion: importacion,
      indiceImportacion: indice,
      partesFijas: partesFijas,
      duracionRef: duracionRef,
    );
    tarea.permitidas.addAll(permitidas);
    importacion?.tareas.add(tarea);
    return _agregar(tarea);
  }

  // ---------- importar una playlist de Spotify / YouTube Music ----------
  // Primero se crea la playlist (con el mismo nombre) y luego cada canción
  // entra a la cola. Las que ya están en la biblioteca no se vuelven a bajar:
  // solo se añaden a la playlist. Así, si se cancela, la playlist ya existe
  // y se puede decidir qué hacer con lo que alcanzó a bajarse.
  Importacion importarPlaylist({
    required PlaylistExterna lista,
    required String formato,
    required bool conLetra,
    required Reproductor reproductor,
  }) {
    final playlist = reproductor.crearPlaylistImportada(lista.nombre);
    final imp = Importacion(
      id: '${DateTime.now().millisecondsSinceEpoch}_${_contador++}',
      nombre: playlist.nombre,
      fuente: lista.fuente,
      playlist: playlist,
      reproductor: reproductor,
      total: lista.pistas.length,
    );
    importaciones.add(imp);
    final revisadas = revisarLista(reproductor, lista);
    for (var i = 0; i < lista.pistas.length; i++) {
      final p = lista.pistas[i];
      final revisada = revisadas[i];
      if (revisada.repetida) {
        imp.repetidas++;
        continue;
      }
      final existente = revisada.existente;
      if (existente != null) {
        imp.yaExistian++;
        _colocar(imp, i, existente.ruta);
        continue;
      }
      // YouTube: se baja el video exacto de la playlist. Spotify: se busca
      // por artista y título (con la duración para acertar la versión).
      final video = p.url;
      encolar(
        texto: video ?? p.texto,
        titulo: p.texto,
        formato: formato,
        conLetra: conLetra,
        reproductor: reproductor,
        importacion: imp,
        indice: i,
        partesFijas: (video != null || p.artista.isEmpty)
            ? null
            : (artista: p.artista, cancion: p.titulo),
        duracionRef: p.duracion,
      );
    }
    notifyListeners();
    return imp;
  }

  // Para cada canción de la lista: si viene repetida o si ya la tienes
  List<({bool repetida, Cancion? existente})> revisarLista(
      Reproductor reproductor, PlaylistExterna lista) {
    final huellas = [
      for (final p in lista.pistas)
        huella(titulo: p.titulo, artista: p.artista, duracion: p.duracion),
    ];
    final repetidas = <int>{};
    for (final (i, j, _) in buscarPares(huellas)) {
      repetidas.add(i > j ? i : j);
    }
    return [
      for (final (i, p) in lista.pistas.indexed)
        (
          repetida: repetidas.contains(i),
          existente: repetidas.contains(i)
              ? null
              : reproductor
                  .parecidaA(
                      titulo: p.titulo,
                      artista: p.artista,
                      duracion: p.duracion)
                  ?.cancion,
        ),
    ];
  }

  // "Es otra canción": se baja de todos modos
  void esOtra(TareaDescarga t) {
    final p = t.parecida;
    if (t.estado != EstadoDescarga.eligiendo || p == null) return;
    t.permitidas.add(p.cancion.ruta);
    t.parecida = null;
    t.estado = EstadoDescarga.enCola;
    t.mensaje = 'En cola';
    _planificar();
  }

  // "Recargar la mía": en vez de bajar otra, se renueva la que ya está
  void recargarParecida(TareaDescarga t) {
    final p = t.parecida;
    if (t.estado != EstadoDescarga.eligiendo || p == null) return;
    t.parecida = null;
    _estado(t, EstadoDescarga.omitida, 'Se recarga la que ya tenías');
    encolarRecarga(
      opciones: OpcionesRecarga(
        canciones: [p.cancion],
        letra: t.conLetra,
        portada: true,
        datos: true,
        audio: true,
        reemplazarLetrasManuales: false,
      ),
      reproductor: t.reproductor,
    );
  }

  // Pone la canción en la playlist en el lugar que tenía en la lista original
  // (aunque las descargas terminen en otro orden)
  void _colocar(Importacion imp, int indice, String ruta) {
    if (indice < 0 || indice >= imp.porIndice.length) return;
    imp.porIndice[indice] = ruta;
    final p = imp.playlist;
    if (p.rutas.contains(ruta)) return;
    var posicion = p.rutas.length;
    for (var j = indice + 1; j < imp.porIndice.length; j++) {
      final siguiente = imp.porIndice[j];
      if (siguiente == null) continue;
      final k = p.rutas.indexOf(siguiente);
      if (k != -1) {
        posicion = k;
        break;
      }
    }
    imp.reproductor.insertarEnPlaylist(p, ruta, posicion);
  }

  // Quita de la pantalla una importación que ya terminó
  void cerrarImportacion(Importacion imp) {
    if (!imp.terminada) return;
    importaciones.remove(imp);
    notifyListeners();
  }

  void cancelarImportacion(Importacion imp) {
    imp.cancelada = true;
    for (final t in imp.tareas) {
      cancelar(t);
    }
    notifyListeners();
  }

  // Lo que la persona elige hacer cuando cancela una importación
  Future<void> resolverImportacion(Importacion imp, DecisionImportacion d) async {
    imp.decidida = true;
    final r = imp.reproductor;
    if (d != DecisionImportacion.dejar) r.borrarPlaylist(imp.playlist);
    if (d == DecisionImportacion.borrarTodo) {
      for (final ruta in List<String>.of(imp.descargadas)) {
        final c = r.biblioteca.where((x) => x.ruta == ruta).firstOrNull;
        if (c != null) await r.quitarDeBiblioteca(c);
      }
      dudosas.removeWhere((t) => t.importacion == imp);
    }
    importaciones.remove(imp);
    notifyListeners();
  }

  // ---------- canciones dudosas ----------

  // La persona decide: [candidata] = bajar esa otra versión; null = dejar la actual
  void resolverDudosa(TareaDescarga t, {InfoDescarga? candidata}) {
    t.revisada = true;
    dudosas.remove(t);
    final url = candidata?.url;
    final ruta = t.rutaFinal;
    if (url != null && ruta != null) {
      _agregar(TareaDescarga(
        id: '${DateTime.now().millisecondsSinceEpoch}_${_contador++}',
        texto: t.titulo,
        titulo: 'Otra versión: ${t.titulo}',
        formato: t.formato,
        reproductor: t.reproductor,
        reemplazo: ReemplazoAudio(ruta: ruta, url: url, pista: t.pistaCatalogo),
      ));
    } else {
      notifyListeners();
    }
  }

  // Cuando termina la última canción de una importación, se avisa
  Future<void> _alTerminarTarea(TareaDescarga t) async {
    final imp = t.importacion;
    if (imp != null && imp.terminada && !imp.notificada) {
      imp.notificada = true;
      if (await _leerAvisar()) {
        unawaited(_motor.notificar(
          titulo: imp.cancelada ? 'Importación cancelada' : 'Playlist importada',
          texto: '${imp.nombre}: ${imp.enPlaylist} de ${imp.total} canciones'
              '${imp.dudosas > 0 ? ' (${imp.dudosas} dudosas)' : ''}',
        ));
      }
    }
    notifyListeners();
  }

  // Una tanda de "Recargar música": cuenta como una sola tarea en la cola
  TareaDescarga encolarRecarga({
    required OpcionesRecarga opciones,
    required Reproductor reproductor,
  }) {
    final n = opciones.canciones.length;
    final tarea = TareaDescarga(
      id: '${DateTime.now().millisecondsSinceEpoch}_${_contador++}',
      texto: 'Recargar música ($n)',
      reproductor: reproductor,
      recarga: opciones,
    );
    return _agregar(tarea);
  }

  TareaDescarga _agregar(TareaDescarga tarea) {
    tareas.add(tarea);
    _recortarHistorial();
    notifyListeners();
    unawaited(_iniciar());
    return tarea;
  }

  void cancelar(TareaDescarga t) {
    if (!t.sePuedeCancelar) return;
    t.cancelarPedido = true;
    // En cola o esperando elección no hay nada corriendo: se cancela ya
    if (t.estado == EstadoDescarga.enCola ||
        t.estado == EstadoDescarga.eligiendo) {
      t.opciones = const [];
      t.parecida = null;
      t.estado = EstadoDescarga.cancelada;
      t.mensaje = 'Descarga cancelada';
      notifyListeners();
    } else {
      final proceso = t.idProceso;
      if (proceso != null) unawaited(_motor.cancelar(proceso));
      // Si está buscando u ocupada con otra cosa, se revisa al terminar ese paso
    }
  }

  // La persona escogió una opción: la tarea vuelve a la cola para bajarse.
  // Conserva su lugar, así que pasa antes que las que se pidieron después.
  void elegir(TareaDescarga t, OpcionDescarga opcion) {
    if (t.estado != EstadoDescarga.eligiendo) return;
    t.elegida = opcion;
    t.opciones = const [];
    t.titulo = '${opcion.artista} - ${opcion.titulo}';
    t.estado = EstadoDescarga.enCola;
    t.mensaje = 'En cola';
    _planificar();
  }

  void limpiarTerminadas() {
    tareas.removeWhere((t) => !t.activa);
    // Una importación cancelada se queda hasta que la persona decida qué hacer
    importaciones.removeWhere((i) => i.terminada && (!i.cancelada || i.decidida));
    notifyListeners();
  }

  // Deja como mucho 15 terminadas en la lista
  void _recortarHistorial() {
    final terminadas = tareas.where((t) => !t.activa).toList();
    for (var i = 0; i < terminadas.length - 15; i++) {
      tareas.remove(terminadas[i]);
    }
  }

  // ---------- cuántas a la vez ----------

  Future<void> _cargarLimite() async {
    final prefs = await SharedPreferences.getInstance();
    limite = (prefs.getInt(_claveSimultaneas) ?? 3).clamp(1, maximoSimultaneas).toInt();
    _limiteCargado = true;
  }

  // La pantalla Descargar lo llama al abrirse para mostrar el valor guardado
  Future<void> cargarLimite() async {
    if (_limiteCargado) return;
    await _cargarLimite();
    notifyListeners();
  }

  Future<void> establecerLimite(int n) async {
    limite = n.clamp(1, maximoSimultaneas).toInt();
    _limiteCargado = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_claveSimultaneas, limite);
    _planificar(); // si subió, arranca las que esperaban
  }

  // ---------- la cola ----------

  Future<void> _iniciar() async {
    if (!_limiteCargado) await _cargarLimite();
    _planificar();
  }

  // Arranca tareas de la cola hasta llenar el límite
  void _planificar() {
    while (_ejecutando < limite) {
      final siguiente =
          tareas.where((t) => t.estado == EstadoDescarga.enCola).firstOrNull;
      if (siguiente == null) break;
      // Se marca ya para que no la vuelva a elegir otra vuelta del ciclo
      siguiente.estado = EstadoDescarga.buscando;
      siguiente.mensaje = 'Buscando...';
      _ejecutando++;
      unawaited(_correr(siguiente));
    }
    notifyListeners();
  }

  Future<void> _correr(TareaDescarga t) async {
    try {
      if (t.recarga != null) {
        await _ejecutarRecarga(t);
      } else if (t.reemplazo != null) {
        await _ejecutarReemplazo(t);
      } else {
        await _ejecutar(t);
      }
    } finally {
      _ejecutando--;
      unawaited(_alTerminarTarea(t));
      _planificar();
      if (_ejecutando == 0 &&
          !tareas.any((x) => x.estado == EstadoDescarga.enCola)) {
        await _detenerServicio();
      }
    }
  }

  Future<void> _detenerServicio() async {
    if (!_servicioActivo) return;
    _servicioActivo = false;
    _ultimaFirmaServicio = '';
    await _motor.servicioDetener();
  }

  Future<bool> _leerAvisar() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(claveAvisarDescargas) ?? true;
  }

  void _estado(TareaDescarga t, EstadoDescarga estado, String mensaje) {
    t.estado = estado;
    t.mensaje = mensaje;
    notifyListeners();
  }

  void _mensaje(TareaDescarga t, String mensaje) {
    t.mensaje = mensaje;
    notifyListeners();
  }

  void _revisarCancelacion(TareaDescarga t) {
    if (t.cancelarPedido) throw _Cancelada();
  }

  // Mantiene vivo el servicio en primer plano y su notificación (una sola
  // para todas las descargas que corren a la vez)
  Future<void> _mostrarServicio(bool avisar) async {
    final enCurso = tareas
        .where((t) =>
            t.activa &&
            t.estado != EstadoDescarga.enCola &&
            t.estado != EstadoDescarga.eligiendo)
        .toList();
    if (enCurso.isEmpty) return;
    final enCola = tareas.where((t) => t.estado == EstadoDescarga.enCola).length;
    var texto = enCurso.length == 1
        ? enCurso.first.titulo
        : '${enCurso.length} descargas en curso';
    if (enCola > 0) texto += ' (+$enCola en cola)';
    final conAvance =
        enCurso.where((t) => t.estado == EstadoDescarga.descargando).toList();
    var porcentaje = conAvance.isEmpty
        ? -1
        : (conAvance.map((t) => t.progreso).reduce((a, b) => a + b) /
                conAvance.length)
            .floor();
    final imp =
        importaciones.where((i) => !i.terminada && !i.cancelada).firstOrNull;
    if (imp != null) {
      texto = 'Importando "${imp.nombre}": ${imp.avanzadas} de ${imp.total}';
      porcentaje = (100 * imp.avance).floor();
    }
    if (_servicioActivo && !avisar) return; // la notificación mínima no cambia
    final firma = '$texto|$porcentaje';
    if (_servicioActivo && firma == _ultimaFirmaServicio) return;
    _ultimaFirmaServicio = firma;
    if (!_servicioActivo) {
      _servicioActivo = true;
      await _motor.servicioIniciar(
        titulo: 'Descargando música',
        texto: texto,
        progreso: porcentaje,
        avisar: avisar,
      );
    } else {
      await _motor.servicioActualizar(
        titulo: 'Descargando música',
        texto: texto,
        progreso: porcentaje,
        avisar: avisar,
      );
    }
  }

  // Busca en YouTube sin que un fallo de una búsqueda tumbe la otra
  Future<List<InfoDescarga>> _buscarSeguro(
    String consulta,
    List<Object> errores,
  ) async {
    try {
      return await _motor.buscar(consulta);
    } catch (e) {
      errores.add(e);
      return const [];
    }
  }

  // Busca la versión oficial en YouTube (compartido por descargar y recargar)
  Future<ResultadoElegido> _buscarOficial({
    required String consulta,
    required List<String> artistas,
    required String? cancion,
    required int duracionRef,
    required String textoOriginal,
  }) async =>
      (await _buscarRanking(
        consulta: consulta,
        artistas: artistas,
        cancion: cancion,
        duracionRef: duracionRef,
        textoOriginal: textoOriginal,
      ))
          .first;

  // Igual que _buscarOficial, pero devuelve todos los resultados del mejor al
  // peor (para ofrecer alternativas en las canciones dudosas)
  Future<List<ResultadoElegido>> _buscarRanking({
    required String consulta,
    required List<String> artistas,
    required String? cancion,
    required int duracionRef,
    required String textoOriginal,
  }) async {
    final errores = <Object>[];
    // "topic" hace que YouTube muestre primero los canales "Artista - Topic"
    final listas = await Future.wait([
      _buscarSeguro('$consulta topic', errores),
      _buscarSeguro(consulta, errores),
    ]);
    final resultados = unirResultados(listas);
    if (resultados.isEmpty) {
      if (errores.isNotEmpty) throw errores.first;
      throw 'No encontré resultados para "$textoOriginal"';
    }
    return rankingResultados(
      resultados,
      consulta: consulta,
      artistas: artistas,
      cancion: cancion,
      duracionRef: duracionRef,
    );
  }

  // ---------- elegir antes de descargar ----------

  // Arma hasta 3 opciones: primero canciones del catálogo (portada exacta) y,
  // si no alcanzan, se completa con videos de YouTube
  Future<List<OpcionDescarga>> _buscarOpciones(String texto) async {
    final partes = separarArtistaCancion(texto);
    var pistas = await Catalogo.instancia.buscarOpciones(
      artista: partes?.artista,
      cancion: partes?.cancion,
      texto: texto,
    );
    // Sin nada: se prueba con las abreviaturas escritas completas
    final corregido = textoCorregido(texto);
    if (pistas.isEmpty && corregido != null) {
      pistas = await Catalogo.instancia.buscarOpciones(texto: corregido);
    }
    final opciones = [for (final p in pistas) OpcionDescarga.catalogo(p)];
    if (opciones.length >= 3) return opciones;

    final errores = <Object>[];
    final videos = await _buscarSeguro(texto, errores);
    opciones.addAll(
      videos.take(3 - opciones.length).map(OpcionDescarga.youtube),
    );
    if (opciones.isEmpty) {
      if (errores.isNotEmpty) throw errores.first;
      throw 'No encontré resultados para "$texto"';
    }
    return opciones;
  }

  // Para un video concreto: solo se usa el catálogo si es claramente la misma
  Future<PistaCatalogo?> _pistaDeVideo(InfoDescarga video) {
    final tituloYT = tituloBase(video.titulo);
    final dividido = separarArtistaCancion(tituloYT);
    return Catalogo.instancia.buscarPista(
      artista: dividido?.artista ?? limpiarArtista(video.canal),
      cancion: dividido?.cancion ?? tituloYT,
      duracionRef: video.duracion,
      estricto: true,
    );
  }

  // ---------- una descarga completa ----------

  Future<void> _ejecutar(TareaDescarga t) async {
    final avisar = await _leerAvisar();
    final carpeta = await carpetaMusica();
    final catalogo = Catalogo.instancia;

    String? nombre;
    String? destino;
    var terminado = false;
    try {
      _estado(t, EstadoDescarga.buscando, 'Buscando...');
      await _mostrarServicio(avisar);

      final enlace = comoEnlace(t.texto);
      final opcion = t.elegida;

      // Con un enlace no se pregunta: ya apunta a un video concreto. Tampoco en
      // una playlist importada (ya trae artista y título): se bajan todas solas
      if (enlace == null && opcion == null && t.importacion == null) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getBool(claveElegirAntes) ?? true) {
          _mensaje(t, 'Buscando opciones...');
          final opciones = await _buscarOpciones(t.texto);
          _revisarCancelacion(t);
          t.opciones = opciones;
          // Se libera el turno: mientras eliges, las demás siguen bajando
          _estado(t, EstadoDescarga.eligiendo, 'Toca la canción que quieres');
          if (avisar) {
            unawaited(_motor.notificar(
                titulo: 'Elige la canción', texto: t.texto));
          }
          return;
        }
      }

      // Si ya elegiste, lo que escribiste deja de usarse para nombre y letra
      final partes = enlace == null && opcion == null
          ? (t.partesFijas ?? separarArtistaCancion(t.texto))
          : null;

      InfoDescarga elegido;
      PistaCatalogo? pista;
      var oficial = true;
      var puntosEleccion = 100;
      var alternativas = <ResultadoElegido>[];

      if (enlace != null) {
        // ---- enlace pegado: se respeta ese video ----
        _mensaje(t, 'Leyendo enlace...');
        final leida = await _motor.info(enlace.toString());
        _revisarCancelacion(t);
        elegido = InfoDescarga(
          titulo: leida.titulo,
          canal: leida.canal,
          duracion: leida.duracion,
          miniatura: leida.miniatura,
          url: enlace.toString(),
        );
        // Solo se usa el catálogo si es claramente la misma canción
        _mensaje(t, 'Buscando la portada exacta...');
        pista = await _pistaDeVideo(elegido);
        _revisarCancelacion(t);
      } else if (opcion?.video != null) {
        // ---- elegiste un video de YouTube: se baja justo ese ----
        elegido = opcion!.video!;
        _mensaje(t, 'Buscando la portada exacta...');
        pista = await _pistaDeVideo(elegido);
        _revisarCancelacion(t);
      } else {
        // ---- "artista - canción" o texto libre ----
        // 1) El catálogo dice cuál es la canción exacta (nombre, artista, duración)
        _mensaje(t, 'Buscando la canción...');
        pista = opcion?.pista ??
            await catalogo.buscarPista(
              artista: partes?.artista,
              cancion: partes?.cancion,
              texto: t.texto,
            );
        final corregido = textoCorregido(t.texto);
        if (pista == null && partes == null && corregido != null) {
          pista = await catalogo.buscarPista(texto: corregido);
        }
        _revisarCancelacion(t);
        // 2) Con eso se busca en YouTube y se elige la versión oficial
        final artistasRef = pista?.artistas ?? [if (partes != null) partes.artista];
        final cancionRef = pista != null ? tituloBase(pista.titulo) : partes?.cancion;
        final artistaTexto =
            artistasRef.isEmpty ? '' : artistaPrincipal(artistasRef.first);
        final consulta = (artistaTexto.isNotEmpty && cancionRef != null)
            ? '$artistaTexto $cancionRef'
            : t.texto;

        _mensaje(t, 'Buscando la versión oficial...');
        final ranking = await _buscarRanking(
          consulta: consulta,
          artistas: artistasRef,
          cancion: cancionRef,
          duracionRef: pista?.duracion ?? t.duracionRef,
          textoOriginal: t.texto,
        );
        _revisarCancelacion(t);
        final eleccion = ranking.first;
        elegido = eleccion.info;
        oficial = eleccion.oficial;
        puntosEleccion = eleccion.puntos;
        // Las 3 mejores alternativas por si la elegida resulta dudosa
        alternativas = ranking
            .skip(1)
            .where((r) => r.info.url != null && r.info.url != eleccion.info.url)
            .take(3)
            .toList();
      }

      final url = elegido.url;
      if (url == null) throw 'No se encontró el enlace de la canción';

      // ---- nombre del archivo ----
      final artistaVideo = limpiarArtista(elegido.canal);
      final tituloVideo = limpiarTitulo(elegido.titulo);
      final String nombreBase;
      if (pista != null) {
        nombreBase = '${pista.artista} - ${tituloBase(pista.titulo)}';
      } else if (partes != null) {
        nombreBase = '${partes.artista} - ${partes.cancion}';
      } else {
        nombreBase = (tituloVideo.contains(' - ') || artistaVideo.isEmpty)
            ? tituloVideo
            : '$artistaVideo - $tituloVideo';
      }
      final base = limpiarNombre(nombreBase);
      t.titulo = pista != null ? '${pista.artista} - ${pista.titulo}' : base;

      // ---- ¿ya la tienes? Entonces no se vuelve a bajar ----
      final String artistaClave;
      final String tituloClave;
      if (pista != null) {
        artistaClave = pista.artista;
        tituloClave = pista.titulo;
      } else if (partes != null) {
        artistaClave = partes.artista;
        tituloClave = partes.cancion;
      } else {
        final dividido = separarArtistaCancion(tituloBase(elegido.titulo));
        artistaClave = dividido?.artista ?? artistaVideo;
        tituloClave = dividido?.cancion ?? tituloVideo;
      }
      // Con el título tal cual del video, para no perder "(Live)", "Remix"...
      final tituloComparar = (pista == null && partes == null)
          ? (separarArtistaCancion(elegido.titulo)?.cancion ?? elegido.titulo)
          : tituloClave;
      final duracionNueva = pista?.duracion ?? elegido.duracion;
      final repetida = t.reproductor.parecidaA(
        titulo: tituloComparar,
        artista: artistaClave,
        duracion: duracionNueva,
        menos: t.permitidas,
      );
      if (repetida != null) {
        final imp = t.importacion;
        if (imp != null) {
          _colocar(imp, t.indiceImportacion, repetida.cancion.ruta);
          _estado(t, EstadoDescarga.omitida, 'Ya estaba en tu biblioteca');
        } else {
          // Se pregunta en la tarjeta: recargar, es otra o cancelar
          t.parecida = repetida;
          _estado(
            t,
            EstadoDescarga.eligiendo,
            'Ya la tienes (${repetida.porcentaje}%): '
            '${repetida.cancion.artista} - ${repetida.cancion.titulo}',
          );
        }
        return;
      }

      // La misma canción pedida dos veces seguidas
      final nuevaHuella = huella(
        titulo: tituloComparar,
        artista: artistaClave,
        duracion: duracionNueva,
      );
      if (tareas.any((o) =>
          o != t &&
          o.activa &&
          o.huellaEnCurso != null &&
          coincidencia(o.huellaEnCurso!, nuevaHuella) >= umbralRepetida)) {
        _estado(t, EstadoDescarga.omitida, 'Esa canción ya se está bajando');
        return;
      }
      t.huellaEnCurso = nuevaHuella;

      // Si ya existe una canción con ese nombre (en cualquier formato), o otra
      // descarga lo está usando: "nombre (2)"
      bool existe(String n) =>
          _nombresReservados.contains(n.toLowerCase()) ||
          [...extensionesAudio, 'opus', 'webm']
              .any((e) => File('${carpeta.path}/$n.$e').existsSync());
      var nombreLibre = base;
      var numero = 2;
      while (existe(nombreLibre)) {
        nombreLibre = '$base ($numero)';
        numero++;
      }
      nombre = nombreLibre;
      _nombresReservados.add(nombreLibre.toLowerCase());

      // OGG = Opus dentro de un contenedor Ogg: yt-dlp lo baja como .opus
      // (sin recodificar) y aquí se renombra a .ogg
      final formatoYtDlp = t.formato == 'ogg' ? 'opus' : t.formato;
      final rutaFinal = '${carpeta.path}/$nombreLibre.${t.formato}';
      destino = rutaFinal;

      // La portada del catálogo se baja mientras se descarga el audio
      final portadaUrl = pista?.portadaUrl;
      final Future<Uint8List?> portadaFuturo = portadaUrl != null
          ? catalogo.descargarPortada(portadaUrl)
          : Future<Uint8List?>.value(null);

      // ---- descargar el audio ----
      _revisarCancelacion(t);
      t.progreso = 0;
      t.idProceso = t.id;
      _estado(t, EstadoDescarga.descargando, 'Iniciando descarga...');
      await _mostrarServicio(avisar);
      _motor.escucharProgreso(t.id, (progreso, eta) {
        t.progreso = progreso;
        t.mensaje = progreso >= 100
            ? 'Procesando audio...'
            : 'Descargando ${progreso.toStringAsFixed(0)}%'
                '${eta > 0 ? ' (faltan $eta s)' : ''}';
        notifyListeners();
        unawaited(_mostrarServicio(avisar));
      });
      await _motor.descargar(
        id: t.id,
        url: url,
        carpeta: carpeta.path,
        nombre: nombreLibre,
        formato: formatoYtDlp,
      );
      _motor.olvidarProgreso(t.id);
      t.idProceso = null;

      // ---- terminar el archivo ----
      _estado(t, EstadoDescarga.procesando, 'Guardando...');
      if (t.formato == 'ogg') {
        final opus = File('${carpeta.path}/$nombreLibre.opus');
        if (opus.existsSync()) await opus.rename(rutaFinal);
      }
      if (!File(rutaFinal).existsSync()) {
        throw 'No se encontró el archivo descargado';
      }

      // Datos exactos y portada del catálogo dentro del archivo
      var portadaPuesta = false;
      if (pista != null) {
        _mensaje(t, 'Poniendo la portada exacta...');
        final bytes = await portadaFuturo;
        if (puedeEscribirEtiquetas(rutaFinal)) {
          final tituloTag = pista.titulo;
          final artistaTag = pista.artistasJuntos;
          final albumTag = pista.album;
          final escrito = await escribirEtiquetasAparte(
            rutaFinal,
            titulo: tituloTag,
            artista: artistaTag,
            album: albumTag,
            portada: bytes,
          );
          portadaPuesta = escrito && bytes != null;
        }
      }

      // Letra sincronizada (con los nombres limpios, no el título crudo del video)
      var letraEncontrada = false;
      if (t.conLetra) {
        _mensaje(t, 'Buscando letra...');
        try {
          final leida = (await leerEnSegundoPlano([rutaFinal])).first;
          final tituloYT = tituloBase(elegido.titulo);
          final dividido = separarArtistaCancion(tituloYT);
          final lrc = await buscarLetraSincronizada(
            titulos: [
              if (pista != null) pista.titulo,
              if (partes != null) partes.cancion,
              dividido?.cancion ?? tituloYT,
              tituloBase(leida.titulo),
            ],
            artistas: [
              if (pista != null) ...[pista.artista, pista.artistasJuntos],
              if (partes != null) partes.artista,
              if (dividido != null) dividido.artista,
              artistaPrincipal(limpiarArtista(elegido.canal)),
              artistaPrincipal(leida.artista),
            ],
            album: pista?.album ?? '',
            duracion: pista?.duracion ?? elegido.duracion,
          );
          if (lrc != null) {
            await File('${sinExtension(rutaFinal)}.lrc').writeAsString(lrc);
            letraEncontrada = true;
          }
        } catch (_) {
          // La letra es opcional: si falla la red, la canción se guarda igual
        }
      }

      await t.reproductor
          .agregarRuta(rutaFinal, distintasDe: t.permitidas);
      terminado = true;

      t.rutaFinal = rutaFinal;
      t.pistaCatalogo = pista;
      t.descargada = elegido;
      // Dudosa: no es de un canal oficial o el puntaje es bajo, y hay otras opciones
      final dudosa = (!oficial || puntosEleccion < 60) && alternativas.isNotEmpty;
      if (dudosa) {
        t.dudosa = true;
        t.alternativas = alternativas;
        dudosas.add(t);
      }
      final imp = t.importacion;
      if (imp != null) {
        imp.descargadas.add(rutaFinal);
        _colocar(imp, t.indiceImportacion, rutaFinal);
      }

      final notas = <String>[
        letraEncontrada
            ? 'con letra sincronizada'
            : (t.conLetra ? 'no se encontró letra' : 'sin letra'),
        if (pista != null)
          portadaPuesta
              ? 'portada de ${pista.fuente}'
              : (puedeEscribirEtiquetas(rutaFinal)
                  ? 'no se pudo poner la portada exacta'
                  : 'OGG no permite cambiar la portada (usa MP3 o FLAC)')
        else
          catalogo.ultimoError ?? 'no se encontró en el catálogo: portada de YouTube',
        if (dudosa) 'DUDOSA: no estoy seguro de que sea la versión correcta',
      ];
      _estado(
        t,
        EstadoDescarga.lista,
        'Listo: ${t.titulo}\n${notas.join(' · ')}',
      );
      if (avisar && t.importacion == null) {
        unawaited(_motor.notificar(titulo: 'Descarga lista', texto: t.titulo));
      }
    } on _Cancelada {
      _estado(t, EstadoDescarga.cancelada, 'Descarga cancelada');
    } on PlatformException catch (e) {
      if (e.code == 'cancelado') {
        _estado(t, EstadoDescarga.cancelada, 'Descarga cancelada');
      } else {
        _estado(t, EstadoDescarga.fallo, 'Falló la descarga:\n${resumirError(e)}');
        if (avisar && t.importacion == null) {
          unawaited(_motor.notificar(titulo: 'Falló la descarga', texto: t.titulo));
        }
      }
    } catch (e) {
      _estado(t, EstadoDescarga.fallo, 'Falló la descarga:\n${resumirError(e)}');
      if (avisar && t.importacion == null) {
        unawaited(_motor.notificar(titulo: 'Falló la descarga', texto: t.titulo));
      }
    } finally {
      _motor.olvidarProgreso(t.id);
      t.idProceso = null;
      if (t.activa && t.estado != EstadoDescarga.eligiendo) {
        // Por si algo salió por un camino no previsto: nunca dejar la tarea "colgada"
        _estado(t, EstadoDescarga.fallo, 'Falló la descarga');
      }
      if (nombre != null) {
        _limpiarSobras(carpeta, nombre, conservar: terminado ? destino : null);
        _nombresReservados.remove(nombre.toLowerCase());
      }
    }
  }

  // ---------- recargar música (letra, portada y, si se quiere, el audio) ----------

  // Cambia el audio de una canción dudosa por la versión que la persona eligió.
  // El nombre, la portada y el álbum exactos se vuelven a poner igual que antes.
  Future<void> _ejecutarReemplazo(TareaDescarga t) async {
    final avisar = await _leerAvisar();
    final op = t.reemplazo!;
    try {
      _estado(t, EstadoDescarga.descargando, 'Bajando la versión elegida...');
      await _mostrarServicio(avisar);
      if (!File(op.ruta).existsSync()) {
        throw 'La canción ya no está en la biblioteca';
      }
      final bajado = await _reemplazarAudio(t, op.ruta, op.url, 0, 1);
      _revisarCancelacion(t);
      if (!bajado) {
        throw 'No se pudo bajar esa versión (la canción quedó como estaba)';
      }
      final pista = op.pista;
      if (pista != null && puedeEscribirEtiquetas(op.ruta)) {
        _estado(t, EstadoDescarga.procesando, 'Poniendo la portada exacta...');
        final portadaUrl = pista.portadaUrl;
        final bytes = portadaUrl == null
            ? null
            : await Catalogo.instancia.descargarPortada(portadaUrl);
        await escribirEtiquetasAparte(
          op.ruta,
          titulo: pista.titulo,
          artista: pista.artistasJuntos,
          album: pista.album,
          portada: bytes,
        );
      }
      await t.reproductor.recargarArchivo(op.ruta);
      t.reproductor.revisarRepetidas(op.ruta);
      _estado(t, EstadoDescarga.lista, 'Listo: versión cambiada');
    } on _Cancelada {
      _estado(t, EstadoDescarga.cancelada, 'Cancelado (la canción quedó como estaba)');
    } on PlatformException catch (e) {
      if (e.code == 'cancelado') {
        _estado(t, EstadoDescarga.cancelada, 'Cancelado (la canción quedó como estaba)');
      } else {
        _estado(t, EstadoDescarga.fallo, 'Falló:\n${resumirError(e)}');
      }
    } catch (e) {
      _estado(t, EstadoDescarga.fallo, 'Falló:\n${resumirError(e)}');
    } finally {
      _motor.olvidarProgreso(t.id);
      t.idProceso = null;
      if (t.activa) _estado(t, EstadoDescarga.fallo, 'Falló');
    }
  }

  Future<void> _ejecutarRecarga(TareaDescarga t) async {
    final op = t.recarga!;
    final avisar = await _leerAvisar();
    final total = op.canciones.length;
    var revisadas = 0;
    var letras = 0, portadas = 0, nombres = 0, audios = 0, cambiadas = 0;
    final sinResultado = <String>[];
    final conFallo = <String>[];
    invertibles.clear();
    try {
      t.titulo = 'Recargando música';
      _estado(t, EstadoDescarga.descargando, 'Preparando...');
      await _mostrarServicio(avisar);
      for (var i = 0; i < total; i++) {
        _revisarCancelacion(t);
        final c = op.canciones[i];
        t.progreso = 100 * i / total;
        t.mensaje = '(${i + 1}/$total) ${c.artista} - ${c.titulo}';
        notifyListeners();
        unawaited(_mostrarServicio(avisar));
        try {
          final r = await _recargarUna(t, c, op, i, total);
          if (r.letra) letras++;
          if (r.portada) portadas++;
          if (r.datos) nombres++;
          if (r.audio) audios++;
          if (r.letra || r.portada || r.datos || r.audio) {
            cambiadas++;
          } else {
            sinResultado.add(c.titulo);
          }
        } on _Cancelada {
          rethrow;
        } on PlatformException catch (e) {
          if (e.code == 'cancelado') throw _Cancelada();
          conFallo.add(c.titulo);
        } catch (_) {
          conFallo.add(c.titulo);
        }
        revisadas = i + 1;
      }
      t.progreso = 100;
      final lineas = <String>[
        'Listo: $cambiadas de $total canciones actualizadas',
        [
          if (op.letra) '$letras letras',
          if (op.portada) '$portadas portadas',
          if (op.datos) '$nombres con nombre y álbum',
          if (op.audio) '$audios audios',
        ].join(' · '),
        if (invertibles.isNotEmpty)
          '${invertibles.length} parecen estar al revés: revísalas en Recargar música',
        if (sinResultado.isNotEmpty)
          '${sinResultado.length} sin cambios (no se encontró coincidencia)',
        if (conFallo.isNotEmpty)
          '${conFallo.length} fallaron: ${conFallo.take(3).join(', ')}'
              '${conFallo.length > 3 ? '...' : ''}',
      ].where((l) => l.isNotEmpty);
      _estado(t, EstadoDescarga.lista, lineas.join('\n'));
      if (avisar) {
        unawaited(_motor.notificar(
          titulo: 'Recarga terminada',
          texto: '$cambiadas de $total canciones actualizadas',
        ));
      }
    } on _Cancelada {
      _estado(
        t,
        EstadoDescarga.cancelada,
        'Recarga cancelada ($revisadas de $total revisadas, $cambiadas actualizadas)',
      );
    } catch (e) {
      _estado(t, EstadoDescarga.fallo, 'Falló la recarga:\n${resumirError(e)}');
    } finally {
      t.idProceso = null;
      if (t.activa) _estado(t, EstadoDescarga.fallo, 'Falló la recarga');
    }
  }

  // Recarga una sola canción. Es experimental: busca con el título y el artista
  // que tenga el archivo, así que puede equivocarse con etiquetas raras.
  Future<({bool letra, bool portada, bool datos, bool audio})> _recargarUna(
    TareaDescarga t,
    Cancion c,
    OpcionesRecarga op,
    int indice,
    int total,
  ) async {
    final catalogo = Catalogo.instancia;
    final ruta = c.ruta;
    var datos = _datosDeCancion(c);
    final duracionArchivo = await duracionAparte(ruta);

    // Interruptor "Invertir orden": se le da la vuelta antes de buscar
    var invertida = false;
    // El orden tal como está escrito en el nombre
    final escrito = separarArtistaCancion(tituloBase(c.titulo)) ?? datos;
    if (op.invertir && escrito.artista.isNotEmpty) {
      datos = (artista: escrito.cancion, cancion: escrito.artista);
      invertida = await escribirEtiquetasAparte(ruta,
          titulo: datos.cancion, artista: datos.artista);
    }

    // 1) Catálogo: la canción exacta (para portada, letra y para elegir el audio)
    final pista = await catalogo.buscarPista(
      artista: datos.artista.isEmpty ? null : datos.artista,
      cancion: datos.artista.isEmpty ? null : datos.cancion,
      texto: datos.artista.isEmpty ? datos.cancion : null,
      duracionRef: duracionArchivo,
    );
    _revisarCancelacion(t);

    // ¿Está al revés? Solo si así no coincide y dándole la vuelta sí.
    // No se cambia sola: se apunta para que la persona la revise
    bool coincide(PistaCatalogo? p, String artista, String cancion) =>
        p != null &&
        parecido(tituloBase(p.titulo), cancion) >= 0.6 &&
        p.artistas.any((a) => parecido(a, artista) >= 0.6);
    if (!op.invertir &&
        escrito.artista.isNotEmpty &&
        puedeEscribirEtiquetas(ruta) &&
        !coincide(pista, datos.artista, datos.cancion)) {
      final alReves = await catalogo.buscarPista(
        artista: escrito.cancion,
        cancion: escrito.artista,
        duracionRef: duracionArchivo,
      );
      _revisarCancelacion(t);
      if (coincide(alReves, escrito.cancion, escrito.artista)) {
        invertibles.removeWhere((x) => x.ruta == ruta);
        invertibles.add((
          ruta: ruta,
          tituloAntes: c.titulo,
          artistaAntes: c.artista,
          titulo: escrito.artista,
          artista: escrito.cancion,
        ));
        // Con el orden dudoso no se toca nada de esta canción
        return (letra: false, portada: false, datos: false, audio: false);
      }
    }

    // 2) Audio (opcional): se baja aparte y solo reemplaza al original si salió bien
    var audioNuevo = false;
    if (op.audio) {
      final artistasRef = pista?.artistas ??
          [if (datos.artista.isNotEmpty) datos.artista];
      final cancionRef = pista != null ? tituloBase(pista.titulo) : datos.cancion;
      final consulta = artistasRef.isEmpty
          ? cancionRef
          : '${artistaPrincipal(artistasRef.first)} $cancionRef';
      final eleccion = await _buscarOficial(
        consulta: consulta,
        artistas: artistasRef,
        cancion: cancionRef,
        duracionRef: pista?.duracion ?? duracionArchivo,
        textoOriginal: consulta,
      );
      _revisarCancelacion(t);
      final url = eleccion.info.url;
      // Si no hay una versión segura se deja el audio como está
      if (url != null && eleccion.puntos >= 60) {
        audioNuevo = await _reemplazarAudio(t, ruta, url, indice, total);
      }
    }
    _revisarCancelacion(t);

    // 3) Portada, nombre y álbum dentro del archivo
    var portadaNueva = false;
    var datosNuevos = false;
    if (pista != null &&
        (op.portada || op.datos || audioNuevo) &&
        puedeEscribirEtiquetas(ruta)) {
      final portadaUrl = pista.portadaUrl;
      final Uint8List? bytes = (op.portada && portadaUrl != null)
          ? await catalogo.descargarPortada(portadaUrl)
          : null;
      // El nombre solo se cambia si la duración también cuadra: así una
      // coincidencia dudosa (otra versión) no renombra tu canción
      final coincide = duracionArchivo == 0 ||
          (pista.duracion - duracionArchivo).abs() <= 8;
      final ponerDatos = audioNuevo || (op.datos && coincide);
      final tituloTag = ponerDatos ? pista.titulo : null;
      final artistaTag = ponerDatos ? pista.artistasJuntos : null;
      final albumTag = ponerDatos ? pista.album : null;
      if (ponerDatos || bytes != null) {
        final escrito = await escribirEtiquetasAparte(
          ruta,
          titulo: tituloTag,
          artista: artistaTag,
          album: albumTag,
          portada: bytes,
        );
        portadaNueva = escrito && bytes != null;
        datosNuevos = escrito && ponerDatos;
      }
    }
    _revisarCancelacion(t);

    // 4) Letra sincronizada
    var letraNueva = false;
    if (op.letra) {
      final esManual = t.reproductor.tieneLetraManual(ruta);
      if (!esManual || op.reemplazarLetrasManuales) {
        final duracion = pista?.duracion ?? duracionArchivo;
        final lrc = await buscarLetraSincronizada(
          titulos: [
            if (pista != null) pista.titulo,
            datos.cancion,
            if (!invertida) tituloBase(c.titulo),
          ],
          artistas: [
            if (pista != null) ...[pista.artista, pista.artistasJuntos],
            if (datos.artista.isNotEmpty) datos.artista,
            if (!invertida) artistaPrincipal(c.artista),
          ],
          album: pista?.album ?? c.album,
          duracion: duracion,
        );
        if (lrc != null) {
          await File('${sinExtension(ruta)}.lrc').writeAsString(lrc);
          letraNueva = true;
        }
      }
    }

    datosNuevos = datosNuevos || invertida;
    if (letraNueva || portadaNueva || datosNuevos || audioNuevo) {
      await t.reproductor.recargarArchivo(ruta);
      // Con los datos nuevos puede haber quedado igual a otra
      if (datosNuevos || audioNuevo) t.reproductor.revisarRepetidas(ruta);
    }
    return (
      letra: letraNueva,
      portada: portadaNueva,
      datos: datosNuevos,
      audio: audioNuevo,
    );
  }

  // Baja el audio con otro nombre y, solo si salió bien, reemplaza al archivo.
  // Mantiene el mismo formato que ya tenía la canción.
  Future<bool> _reemplazarAudio(
    TareaDescarga t,
    String ruta,
    String url,
    int indice,
    int total,
  ) async {
    final carpeta = File(ruta).parent;
    final extension = ruta.substring(ruta.lastIndexOf('.') + 1).toLowerCase();
    final formatoYtDlp = extension == 'ogg' ? 'opus' : extension;
    final temporal = '__recarga_${t.id}_$indice';
    final proceso = '${t.id}_$indice';
    t.idProceso = proceso;
    _motor.escucharProgreso(proceso, (progreso, eta) {
      final prefijo = total > 1 ? '(${indice + 1}/$total) ' : '';
      t.mensaje = '${prefijo}Bajando audio ${progreso.floor()}%';
      notifyListeners();
    });
    try {
      await _motor.descargar(
        id: proceso,
        url: url,
        carpeta: carpeta.path,
        nombre: temporal,
        formato: formatoYtDlp,
      );
      if (extension == 'ogg') {
        final opus = File('${carpeta.path}/$temporal.opus');
        if (opus.existsSync()) await opus.rename('${carpeta.path}/$temporal.ogg');
      }
      final nuevo = File('${carpeta.path}/$temporal.$extension');
      if (nuevo.existsSync() && nuevo.lengthSync() > 10000) {
        await nuevo.rename(ruta); // reemplaza al original
        return true;
      }
      return false;
    } finally {
      _motor.olvidarProgreso(proceso);
      t.idProceso = null;
      _limpiarSobras(carpeta, temporal);
    }
  }

  // Artista y título "de verdad" de una canción de la biblioteca, aunque las
  // etiquetas sean viejas o estén mal ("Artista - Canción (Sub Español)", etc.)
  ({String artista, String cancion}) _datosDeCancion(Cancion c) {
    final titulo = tituloBase(c.titulo);
    final desconocido =
        c.artista.trim().isEmpty || c.artista == 'Artista desconocido';
    var dividido = separarArtistaCancion(titulo);
    if (dividido == null && desconocido) {
      final archivo = c.ruta.split(RegExp(r'[\\/]')).last;
      dividido = separarArtistaCancion(sinExtension(archivo));
    }
    if (dividido != null) {
      final mismoArtista = !desconocido &&
          normalizar(dividido.artista) == normalizar(artistaPrincipal(c.artista));
      if (desconocido || mismoArtista) {
        return (artista: dividido.artista, cancion: tituloBase(dividido.cancion));
      }
    }
    return (
      artista: desconocido ? '' : artistaPrincipal(c.artista),
      cancion: titulo,
    );
  }

  // Borra archivos a medias o la miniatura suelta que dejó yt-dlp
  void _limpiarSobras(Directory carpeta, String nombre, {String? conservar}) {
    try {
      for (final f in carpeta.listSync()) {
        if (f is! File) continue;
        final archivo = f.uri.pathSegments.last;
        if (!archivo.startsWith('$nombre.')) continue;
        if (f.path == conservar) continue;
        if (conservar != null && f.path == '${sinExtension(conservar)}.lrc') {
          continue;
        }
        f.deleteSync();
      }
    } catch (_) {}
  }
}
