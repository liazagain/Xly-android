import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'busqueda.dart';
import 'catalogo.dart';
import 'etiquetas.dart';
import 'letras.dart';
import 'main.dart';
import 'motor_descargas.dart';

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
  });

  final List<Cancion> canciones;
  final bool letra;
  final bool portada;
  final bool datos; // nombre, artista y álbum
  final bool audio; // volver a bajar el audio y reemplazar el archivo
  final bool reemplazarLetrasManuales;
}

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

class TareaDescarga {
  TareaDescarga({
    required this.id,
    required this.texto,
    required this.reproductor,
    this.formato = 'mp3',
    this.conLetra = true,
    this.recarga,
  }) : titulo = texto;

  final String id;
  final String texto; // lo que escribió la persona (enlace o "artista - canción")
  final String formato; // mp3, ogg o flac
  final bool conLetra;
  final Reproductor reproductor;
  final OpcionesRecarga? recarga; // si no es null, es una tanda de "Recargar música"

  EstadoDescarga estado = EstadoDescarga.enCola;
  String titulo; // lo que se muestra (se corrige al saber la canción real)
  String mensaje = 'En cola';
  double progreso = 0; // 0 a 100
  bool cancelarPedido = false;
  List<OpcionDescarga> opciones = const []; // para elegir antes de descargar
  OpcionDescarga? elegida;
  String? idProceso; // id del yt-dlp que está corriendo ahora (para cancelarlo)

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

class _Cancelada implements Exception {}

class GestorDescargas extends ChangeNotifier {
  GestorDescargas._();
  static final GestorDescargas instancia = GestorDescargas._();

  final MotorDescargas _motor = MotorDescargas.instancia;
  final List<TareaDescarga> tareas = [];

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
  }) {
    final tarea = TareaDescarga(
      id: '${DateTime.now().millisecondsSinceEpoch}_${_contador++}',
      texto: texto,
      formato: formato,
      conLetra: conLetra,
      reproductor: reproductor,
    );
    return _agregar(tarea);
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
      } else {
        await _ejecutar(t);
      }
    } finally {
      _ejecutando--;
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
    final porcentaje = conAvance.isEmpty
        ? -1
        : (conAvance.map((t) => t.progreso).reduce((a, b) => a + b) /
                conAvance.length)
            .floor();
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
    return elegirResultado(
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
    final pistas = await Catalogo.instancia.buscarOpciones(
      artista: partes?.artista,
      cancion: partes?.cancion,
      texto: texto,
    );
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

      // Con un enlace no se pregunta: ya apunta a un video concreto
      if (enlace == null && opcion == null) {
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
          ? separarArtistaCancion(t.texto)
          : null;

      InfoDescarga elegido;
      PistaCatalogo? pista;
      var oficial = true;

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
        final eleccion = await _buscarOficial(
          consulta: consulta,
          artistas: artistasRef,
          cancion: cancionRef,
          duracionRef: pista?.duracion ?? 0,
          textoOriginal: t.texto,
        );
        _revisarCancelacion(t);
        elegido = eleccion.info;
        oficial = eleccion.oficial;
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

      await t.reproductor.agregarRuta(rutaFinal);
      terminado = true;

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
        if (!oficial) 'no encontré la versión oficial, revisa que sea la correcta',
      ];
      _estado(
        t,
        EstadoDescarga.lista,
        'Listo: ${t.titulo}\n${notas.join(' · ')}',
      );
      if (avisar) {
        unawaited(_motor.notificar(titulo: 'Descarga lista', texto: t.titulo));
      }
    } on _Cancelada {
      _estado(t, EstadoDescarga.cancelada, 'Descarga cancelada');
    } on PlatformException catch (e) {
      if (e.code == 'cancelado') {
        _estado(t, EstadoDescarga.cancelada, 'Descarga cancelada');
      } else {
        _estado(t, EstadoDescarga.fallo, 'Falló la descarga:\n${resumirError(e)}');
        if (avisar) {
          unawaited(_motor.notificar(titulo: 'Falló la descarga', texto: t.titulo));
        }
      }
    } catch (e) {
      _estado(t, EstadoDescarga.fallo, 'Falló la descarga:\n${resumirError(e)}');
      if (avisar) {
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

  Future<void> _ejecutarRecarga(TareaDescarga t) async {
    final op = t.recarga!;
    final avisar = await _leerAvisar();
    final total = op.canciones.length;
    var revisadas = 0;
    var letras = 0, portadas = 0, nombres = 0, audios = 0, cambiadas = 0;
    final sinResultado = <String>[];
    final conFallo = <String>[];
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
    final datos = _datosDeCancion(c);
    final duracionArchivo = await duracionAparte(ruta);

    // 1) Catálogo: la canción exacta (para portada, letra y para elegir el audio)
    final pista = await catalogo.buscarPista(
      artista: datos.artista.isEmpty ? null : datos.artista,
      cancion: datos.artista.isEmpty ? null : datos.cancion,
      texto: datos.artista.isEmpty ? datos.cancion : null,
      duracionRef: duracionArchivo,
    );
    _revisarCancelacion(t);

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
            tituloBase(c.titulo),
          ],
          artistas: [
            if (pista != null) ...[pista.artista, pista.artistasJuntos],
            if (datos.artista.isNotEmpty) datos.artista,
            artistaPrincipal(c.artista),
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

    if (letraNueva || portadaNueva || datosNuevos || audioNuevo) {
      await t.reproductor.recargarArchivo(ruta);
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
      t.mensaje = '(${indice + 1}/$total) Bajando audio ${progreso.floor()}%';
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
