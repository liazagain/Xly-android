import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide Playlist; // tenemos la nuestra
import 'package:shared_preferences/shared_preferences.dart';

import 'cache_biblioteca.dart';
import 'coincidencia.dart';
import 'elegir_musica.dart';
import 'lrc.dart';
import 'main.dart';
import 'orden.dart';

// =============================================================
//  EL REPRODUCTOR (toda la lógica, separada de las pantallas)
//  ChangeNotifier = avisa a las pantallas cuando algo cambia
// =============================================================
enum Repetir { nada, todas, una }

// Dos canciones que parecen ser la misma ([a] es la más antigua)
typedef ParRepetido = ({Cancion a, Cancion b, int porcentaje});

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
  // Cuándo se agregó cada canción (milisegundos) y el orden que eligió la
  // persona en cada lista (id de la lista -> nombre del orden)
  final Map<String, int> fechasAgregada = {};
  final Map<String, String> _ordenes = {};

  final List<StreamSubscription> _avisos = [];
  final Random _azar = Random();
  SharedPreferences? _prefs;
  Timer? _temporizadorVolumen;
  bool _bibliotecaLista = false; // true cuando ya se cargó la guardada
  // Se completa cuando ya se puede reproducir (biblioteca y sesión listas)
  final Completer<void> _listo = Completer<void>();
  bool _playEnEspera = false;
  Timer? _temporizadorSesion;
  String _ultimaCola = '';

  // La pantalla pone aquí cómo mostrar errores
  void Function(String mensaje)? alError;

  // ...y aquí cómo preguntar cuál conservar cuando hay repetidas
  void Function(List<ParRepetido> pares)? alRepetidas;

  // Parejas que la persona dijo que NO son la misma
  final Set<String> _distintas = {};
  final Map<String, Huella> _huellas = {};
  String _ultimoTexto = '';
  List<({Cancion cancion, int porcentaje})> _ultimasParecidas = const [];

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
  // Con aleatorio, la cola está barajada; aquí se guarda su orden normal
  List<String> _ordenNormal = [];
  Repetir repetir = Repetir.nada;

  // Opciones
  double velocidad = 1.0;
  bool cambiarTono = false; // false = el tono se mantiene al cambiar velocidad
  bool mostrarLetras = true;
  bool coloresDePortada = true;
  // Lo que tardan en sonar los audífonos (milisegundos), para la letra
  int retrasoAudio = 0;
  bool animarLetras = true;

  // Por dónde va lo que se está OYENDO (con audífonos lentos, va atrás)
  Duration get posicionOida {
    final oida = posicion - Duration(milliseconds: retrasoAudio);
    return oida.isNegative ? Duration.zero : oida;
  }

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
      if (linea.tiempo <= posicionOida) {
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
    coloresDePortada = prefs.getBool('coloresDePortada') ?? true;
    retrasoAudio = prefs.getInt('retrasoAudio') ?? 0;
    animarLetras = prefs.getBool('animarLetras') ?? true;
    _distintas.addAll(prefs.getStringList('distintas') ?? []);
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
    try {
      final json = prefs.getString('fechas');
      if (json != null) {
        (jsonDecode(json) as Map<String, dynamic>)
            .forEach((k, v) => fechasAgregada[k] = (v as num).toInt());
      }
    } catch (_) {}
    try {
      final json = prefs.getString('ordenes');
      if (json != null) {
        (jsonDecode(json) as Map<String, dynamic>)
            .forEach((k, v) => _ordenes[k] = v as String);
      }
    } catch (_) {}

    await _aplicarTono();

    // La biblioteca se lee en segundo plano para que la ventana abra rápido
    final rutas = (prefs.getStringList('biblioteca') ?? [])
        .where((ruta) => File(ruta).existsSync())
        .toList();
    if (rutas.isEmpty) {
      _bibliotecaLista = true;
      _listo.complete();
    } else {
      unawaited(_cargarBiblioteca(rutas));
    }
  }

  Future<void> _cargarBiblioteca(List<String> rutas) async {
    leyendoArchivos = true;
    notifyListeners();
    try {
      var cargadas = await leerConCache(rutas);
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
    // Migración (1.5.0): las canciones guardadas por versiones anteriores no
    // tienen fecha de añadido; se toma la del archivo. Solo se hace una vez
    // por canción, así que las playlists y todo lo demás quedan igual.
    for (final c in biblioteca) {
      if (fechasAgregada.containsKey(c.ruta)) continue;
      try {
        fechasAgregada[c.ruta] =
            File(c.ruta).lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}
    }
    _bibliotecaLista = true;
    try {
      await _restaurarSesion();
    } catch (_) {
      // sin sesión guardada se empieza de cero, como antes
    }
    leyendoArchivos = false;
    _listo.complete();
    _guardar();
    notifyListeners();
  }

  // ---------- Dónde te quedaste ----------

  // Cada cambio programa un guardado (como mucho uno cada 3 segundos)
  @override
  void notifyListeners() {
    super.notifyListeners();
    if (!_listo.isCompleted || _temporizadorSesion != null) return;
    _temporizadorSesion = Timer(const Duration(seconds: 3), () {
      _temporizadorSesion = null;
      guardarSesion();
    });
  }

  // También se llama al salir de la app, sin esperar al temporizador
  void guardarSesion() {
    final p = _prefs;
    if (p == null || !_listo.isCompleted) return;
    // La cola puede ser larga: solo se escribe si cambió
    final datos = jsonEncode({
      'cola': [for (final c in cola) c.ruta],
      'ordenNormal': _ordenNormal,
      'lista': listaActivaId,
      'aleatorio': aleatorio,
      'repetir': repetir.index,
    });
    if (datos != _ultimaCola) {
      _ultimaCola = datos;
      p.setString('sesionCola', datos);
    }
    final ruta = cancionActual?.ruta;
    if (ruta == null) {
      p.remove('sesionCancion');
    } else {
      p.setString('sesionCancion', ruta);
      p.setInt('sesionPosicion', posicion.inMilliseconds);
    }
  }

  Future<void> _restaurarSesion() async {
    final p = _prefs;
    final texto = p?.getString('sesionCola');
    if (p == null || texto == null || cola.isNotEmpty) return;
    final datos = jsonDecode(texto) as Map<String, dynamic>;
    aleatorio = datos['aleatorio'] == true;
    final modo = (datos['repetir'] as num?)?.toInt() ?? 0;
    repetir = Repetir.values[modo.clamp(0, Repetir.values.length - 1)];
    listaActivaId = datos['lista'] as String?;
    _ordenNormal = List<String>.from(datos['ordenNormal'] as List? ?? []);
    final porRuta = {for (final c in biblioteca) c.ruta: c};
    cola.addAll([
      for (final ruta in datos['cola'] as List)
        if (porRuta[ruta] != null) porRuta[ruta]!,
    ]);

    final ruta = p.getString('sesionCancion');
    final i = cola.indexWhere((c) => c.ruta == ruta);
    if (i == -1) return;
    actual = i;
    final momento = Duration(milliseconds: p.getInt('sesionPosicion') ?? 0);
    // Queda en pausa, en el mismo minuto (y no cuenta como reproducción)
    await player.open(Media(cola[i].ruta, start: momento), play: false);
    posicion = momento;
  }

  // Espera a que cargue la biblioteca. false = ya había otra pulsación de
  // play esperando (así varias pulsaciones no se anulan entre sí)
  Future<bool> _esperarCarga() async {
    if (_listo.isCompleted) return true;
    if (_playEnEspera) return false;
    _playEnEspera = true;
    await _listo.future;
    _playEnEspera = false;
    return true;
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
    p.setString('fechas', jsonEncode(fechasAgregada));
    p.setString('ordenes', jsonEncode(_ordenes));
    p.setStringList('distintas', _distintas.toList());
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

  // Las marcadas en la lista de música del teléfono.
  // [reemplazan]: audio elegido -> canciones de Xly que sustituye
  // [distintasDe]: audio elegido -> rutas u otros audios que NO son la misma
  Future<void> agregarDelTelefono(
    List<AudioTelefono> elegidas, {
    Map<int, Set<String>> reemplazan = const {},
    Map<int, Set<String>> distintasDeXly = const {},
    Set<(int, int)> distintasEntreSi = const {},
  }) async {
    if (leyendoArchivos) return;
    final rutaDe = <int, String>{};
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
            rutaDe[a.id] = destino.path;
            return destino.path;
          },
        ),
    ], antesDeRevisar: () async {
      distintasDeXly.forEach((id, rutas) {
        final nueva = rutaDe[id];
        if (nueva == null) return;
        for (final otra in rutas) {
          marcarDistintas(nueva, otra);
        }
      });
      for (final (x, y) in distintasEntreSi) {
        final a = rutaDe[x], b = rutaDe[y];
        if (a != null && b != null) marcarDistintas(a, b);
      }
      for (final MapEntry(key: id, value: rutas) in reemplazan.entries) {
        final nueva = biblioteca.where((c) => c.ruta == rutaDe[id]).firstOrNull;
        if (nueva == null) continue;
        for (final ruta in rutas) {
          final vieja = biblioteca.where((c) => c.ruta == ruta).firstOrNull;
          if (vieja != null) await conservar(nueva, vieja);
        }
      }
    });
  }

  // Copia cada archivo por separado: si uno falla, los demás se agregan
  Future<void> _copiarYAgregar(
    List<(String, Future<String> Function(Directory))> archivos, {
    Future<void> Function()? antesDeRevisar,
  }) async {
    if (archivos.isEmpty) return;

    leyendoArchivos = true;
    notifyListeners();
    final fallidos = <String>[];
    var repetidas = 0;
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
        // El mismo archivo con otro nombre no entra: se borra la copia que
        // acaba de hacerse (el original no se toca)
        for (final ruta in rutas.toList()) {
          if (await _esCopiaExacta(ruta, rutas)) {
            repetidas++;
            rutas.remove(ruta);
            try {
              File(ruta).deleteSync();
              final lrc = File('${sinExtension(ruta)}.lrc');
              if (lrc.existsSync()) lrc.deleteSync();
            } catch (_) {}
          }
        }
        final nuevas = await leerEnSegundoPlano(rutas.toList());
        final ahora = DateTime.now().millisecondsSinceEpoch;
        for (final c in nuevas) {
          fechasAgregada.putIfAbsent(c.ruta, () => ahora);
        }
        biblioteca.addAll(nuevas);
        if (listaActivaId == 'biblioteca') cola.addAll(nuevas);
        _guardar();
        await antesDeRevisar?.call();
        _preguntarRepetidas({for (final c in nuevas) c.ruta});
      }
    } catch (e) {
      alError?.call('No se pudieron agregar los archivos: $e');
    }
    if (fallidos.isNotEmpty) {
      alError?.call('No se pudieron agregar ${fallidos.length}: '
          '${fallidos.take(3).join(', ')}');
    }
    if (repetidas > 0) {
      alError?.call(repetidas == 1
          ? 'Un archivo era idéntico a una canción que ya tienes, no se agregó'
          : '$repetidas archivos eran idénticos a canciones que ya tienes, no se agregaron');
    }
    avanceAgregar = '';
    leyendoArchivos = false;
    notifyListeners();
  }

  // true si [ruta] es byte por byte otra canción que ya está (o que viene antes
  // en la misma tanda)
  Future<bool> _esCopiaExacta(String ruta, Set<String> tanda) async {
    try {
      final archivo = File(ruta);
      final tamano = archivo.lengthSync();
      Uint8List? bytes;
      for (final otra in [
        ...biblioteca.map((c) => c.ruta),
        ...tanda.takeWhile((r) => r != ruta),
      ]) {
        final f = File(otra);
        if (otra == ruta || !f.existsSync() || f.lengthSync() != tamano) continue;
        bytes ??= await archivo.readAsBytes();
        if (listEquals(bytes, await f.readAsBytes())) return true;
      }
    } catch (_) {}
    return false;
  }

  // Agrega a la biblioteca un archivo que ya está en la carpeta de la app
  // (por ejemplo, una descarga). Si tiene un .lrc con el mismo nombre, lo toma.
  Future<void> agregarRuta(String ruta,
      {Set<String> distintasDe = const {}}) async {
    if (biblioteca.any((c) => c.ruta == ruta)) return;
    try {
      final nuevas = await leerEnSegundoPlano([ruta]);
      final ahora = DateTime.now().millisecondsSinceEpoch;
      for (final c in nuevas) {
        fechasAgregada.putIfAbsent(c.ruta, () => ahora);
      }
      biblioteca.addAll(nuevas);
      if (listaActivaId == 'biblioteca') cola.addAll(nuevas);
      for (final otra in distintasDe) {
        marcarDistintas(ruta, otra);
      }
      _guardar();
      _preguntarRepetidas({ruta});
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

  // true si hay un archivo de letra (aunque todavía no tenga tiempos)
  bool tieneArchivoLetra(String ruta) =>
      File('${sinExtension(ruta)}.lrc').existsSync();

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
      // El archivo cambió: se vuelve a comparar desde cero
      _huellas.clear();
      _ultimoTexto = '';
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
    fechasAgregada.remove(c.ruta);
    for (final p in playlists) {
      p.rutas.remove(c.ruta);
    }
    _guardar();
    notifyListeners();

    // Borra la copia de la app (tu archivo original no se toca)
    try {
      // "x.mp3" y "x.m4a" comparten "x.lrc": no se borra si otra la usa
      final letraEnUso =
          biblioteca.any((x) => sinExtension(x.ruta) == sinExtension(c.ruta));
      for (final ruta in [
        c.ruta,
        if (!letraEnUso) '${sinExtension(c.ruta)}.lrc',
      ]) {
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

  // ---------- Orden de las listas ----------

  int fechaDe(Cancion c) => fechasAgregada[c.ruta] ?? 0;

  // El orden elegido para una lista; si no hay (o ya no existe) el [porDefecto]
  Orden ordenDe(String idLista, Orden porDefecto, List<Orden> disponibles) {
    final guardado = ordenDeNombre(_ordenes[idLista]);
    return (guardado != null && disponibles.contains(guardado))
        ? guardado
        : porDefecto;
  }

  void cambiarOrden(String idLista, Orden orden) {
    _ordenes[idLista] = orden.name;
    _guardar();
    notifyListeners();
  }

  List<Cancion> ordenarCanciones(List<Cancion> lista, Orden orden) => ordenar(
        lista,
        orden,
        titulo: (c) => c.titulo,
        artista: (c) => c.artista,
        album: (c) => c.album,
        fecha: fechaDe,
      );

  // ---------- Comprobar repetidas ----------

  Huella huellaDe(Cancion c) {
    final clave =
        '${c.ruta}\n${c.titulo}\n${c.artista}\n${c.duracion}';
    return _huellas.putIfAbsent(clave, () {
      var tamano = 0;
      try {
        tamano = File(c.ruta).lengthSync();
      } catch (_) {}
      return huella(
        titulo: c.titulo,
        artista: c.artista,
        duracion: c.duracion,
        tamano: tamano,
      );
    });
  }

  String _clavePar(String a, String b) =>
      a.compareTo(b) < 0 ? '$a\n$b' : '$b\n$a';

  bool sonDistintas(String a, String b) => _distintas.contains(_clavePar(a, b));

  void marcarDistintas(String a, String b) {
    _distintas.add(_clavePar(a, b));
    _guardar();
    notifyListeners();
  }

  // Las parejas repetidas de la biblioteca; con [soloDe], solo las que
  // incluyen alguna de esas rutas
  List<ParRepetido> buscarRepetidas({Set<String>? soloDe}) {
    final canciones = List<Cancion>.of(biblioteca);
    return [
      for (final (i, j, porcentaje)
          in buscarPares([for (final c in canciones) huellaDe(c)]))
        if ((soloDe == null ||
                soloDe.contains(canciones[i].ruta) ||
                soloDe.contains(canciones[j].ruta)) &&
            !sonDistintas(canciones[i].ruta, canciones[j].ruta))
          (a: canciones[i], b: canciones[j], porcentaje: porcentaje),
    ];
  }

  void _preguntarRepetidas(Set<String> rutas) {
    final pares = buscarRepetidas(soloDe: rutas);
    if (pares.isNotEmpty) alRepetidas?.call(pares);
  }

  // Después de recargar, dos canciones pueden quedar iguales
  void revisarRepetidas(String ruta) => _preguntarRepetidas({ruta});

  bool sigueSiendoPar(ParRepetido p) =>
      biblioteca.any((c) => c.ruta == p.a.ruta) &&
      biblioteca.any((c) => c.ruta == p.b.ruta) &&
      !sonDistintas(p.a.ruta, p.b.ruta);

  // La canción de Xly que más se parece, si supera el umbral
  ({Cancion cancion, int porcentaje})? parecidaA({
    required String titulo,
    required String artista,
    int duracion = 0,
    Set<String> menos = const {},
  }) {
    final buscada =
        huella(titulo: titulo, artista: artista, duracion: duracion);
    ({Cancion cancion, int porcentaje})? mejor;
    for (final c in biblioteca) {
      if (menos.contains(c.ruta)) continue;
      final p = coincidencia(buscada, huellaDe(c));
      if (p >= umbralRepetida && p > (mejor?.porcentaje ?? 0)) {
        mejor = (cancion: c, porcentaje: p);
      }
    }
    return mejor;
  }

  // Las de Xly que se parecen a lo escrito en Descargar (de más a menos)
  List<({Cancion cancion, int porcentaje})> parecidasATexto(String texto) {
    if (texto.trim().length < 3) return const [];
    // La pantalla lo pide en cada redibujo: se recuerda la última respuesta
    final firma = '${biblioteca.length}\n$texto';
    if (firma == _ultimoTexto) return _ultimasParecidas;
    final comparar = comparadorTexto(texto);
    final lista = [
      for (final c in biblioteca)
        (cancion: c, porcentaje: comparar(huellaDe(c))),
    ].where((e) => e.porcentaje >= 60).toList()
      ..sort((a, b) => b.porcentaje.compareTo(a.porcentaje));
    _ultimoTexto = firma;
    return _ultimasParecidas = lista.take(3).toList();
  }

  // En qué playlists está cada canción (para buscar con "!playlist")
  Map<String, List<String>> listasPorRuta() {
    final mapa = <String, List<String>>{};
    for (final p in playlists) {
      for (final ruta in p.rutas) {
        mapa.putIfAbsent(ruta, () => []).add(p.nombre);
      }
    }
    return mapa;
  }

  // Se queda [queda] y se quita [sale]. La que queda hereda el corazón, el
  // lugar en las playlists, las veces escuchada, la fecha y la letra
  Future<void> conservar(Cancion queda, Cancion sale) async {
    if (queda.ruta == sale.ruta) return;
    if (favoritas.contains(sale.ruta)) favoritas.add(queda.ruta);
    for (final p in playlists) {
      final i = p.rutas.indexOf(sale.ruta);
      if (i == -1) continue;
      if (p.rutas.contains(queda.ruta)) {
        p.rutas.removeAt(i);
      } else {
        p.rutas[i] = queda.ruta;
      }
    }
    final veces = reproducciones[sale.ruta] ?? 0;
    if (veces > 0) {
      reproducciones[queda.ruta] = (reproducciones[queda.ruta] ?? 0) + veces;
    }
    final fecha = fechasAgregada[sale.ruta];
    if (fecha != null && fecha < (fechasAgregada[queda.ruta] ?? fecha + 1)) {
      fechasAgregada[queda.ruta] = fecha;
    }
    final letra = textoLetra(sale.ruta);
    if (letra.isNotEmpty && textoLetra(queda.ruta).isEmpty) {
      await guardarLetra(queda.ruta, letra);
      if (!_letrasManuales.containsKey(sale.ruta)) {
        _letrasManuales.remove(queda.ruta);
      }
    }
    final lugarNormal = _ordenNormal.indexOf(sale.ruta);
    if (lugarNormal != -1) _ordenNormal[lugarNormal] = queda.ruta;
    // Si la que sale está en la cola, la otra toma su lugar
    final i = cola.indexWhere((c) => c.ruta == sale.ruta);
    if (i != -1 && !cola.any((c) => c.ruta == queda.ruta)) {
      final actualizada =
          biblioteca.where((c) => c.ruta == queda.ruta).firstOrNull ?? queda;
      final seguir = i == actual && sonando;
      if (i == actual) await player.stop();
      cola[i] = actualizada;
      if (i == actual) {
        posicion = Duration.zero;
        termino = true;
        if (seguir) await reproducir(i);
      }
    }
    await quitarDeBiblioteca(sale);
  }

  // ---------- Cambios de varias canciones a la vez ----------

  // Crea una playlist vacía para una importación (si el nombre ya existe,
  // le agrega " (2)")
  Playlist crearPlaylistImportada(String nombre) {
    final base = nombre.trim().isEmpty ? 'Playlist importada' : nombre.trim();
    var nombreFinal = base;
    var n = 2;
    while (playlists
        .any((p) => p.nombre.toLowerCase() == nombreFinal.toLowerCase())) {
      nombreFinal = '$base ($n)';
      n++;
    }
    var id = DateTime.now().millisecondsSinceEpoch;
    while (playlists.any((p) => p.id == '$id')) {
      id++;
    }
    final p = Playlist(id: '$id', nombre: nombreFinal);
    playlists.add(p);
    _guardar();
    notifyListeners();
    return p;
  }

  void insertarEnPlaylist(Playlist p, String ruta, int posicion) {
    if (p.rutas.contains(ruta)) return;
    p.rutas.insert(posicion.clamp(0, p.rutas.length), ruta);
    _guardar();
    notifyListeners();
  }

  // Agrega canciones al final de la playlist (las que ya estaban no se repiten).
  // Devuelve cuántas se agregaron.
  int agregarAPlaylist(Playlist p, Iterable<String> rutas) {
    var agregadas = 0;
    for (final ruta in rutas) {
      if (p.rutas.contains(ruta)) continue;
      p.rutas.add(ruta);
      agregadas++;
    }
    if (agregadas > 0) {
      _guardar();
      notifyListeners();
    }
    return agregadas;
  }

  void quitarVariasDePlaylist(Playlist p, Set<String> rutas) {
    p.rutas.removeWhere(rutas.contains);
    _guardar();
    notifyListeners();
  }

  // Si todas ya son favoritas las quita; si no, las marca todas
  void alternarFavoritas(Iterable<String> rutas) {
    final lista = rutas.toList();
    if (lista.isEmpty) return;
    if (lista.every(favoritas.contains)) {
      favoritas.removeAll(lista);
    } else {
      favoritas.addAll(lista);
    }
    _guardar();
    notifyListeners();
  }

  Future<void> quitarVariasDeBiblioteca(List<Cancion> canciones) async {
    for (final c in canciones) {
      await quitarDeBiblioteca(c);
    }
  }

  // Mueve una canción dentro de la playlist (posiciones de las canciones que
  // se ven; si algún archivo ya no existe, queda al final)
  void reordenarPlaylist(Playlist p, int de, int a) {
    final visibles = cancionesDe(p).map((c) => c.ruta).toList();
    if (de < 0 || de >= visibles.length) return;
    final ruta = visibles.removeAt(de);
    visibles.insert(a.clamp(0, visibles.length), ruta);
    final conocidas = visibles.toSet();
    final perdidas = p.rutas.where((r) => !conocidas.contains(r)).toList();
    p.rutas
      ..clear()
      ..addAll(visibles)
      ..addAll(perdidas);
    _guardar();
    notifyListeners();
  }

  // Mueve una playlist en el Menú (su orden "personalizado")
  void moverPlaylist(int de, int a) {
    if (de < 0 || de >= playlists.length) return;
    final p = playlists.removeAt(de);
    playlists.insert(a.clamp(0, playlists.length), p);
    _guardar();
    notifyListeners();
  }

  // ---------- Reproducción ----------

  // Pone una lista como cola y empieza por la canción [indice]
  Future<void> reproducirLista(
      String id, List<Cancion> lista, int indice) async {
    if (lista.isEmpty || _cargando) return;
    cola
      ..clear()
      ..addAll(lista);
    listaActivaId = id;
    if (aleatorio) {
      actual = indice;
      _barajar(); // la elegida queda primera
      indice = 0;
    }
    await reproducir(indice);
  }

  // Arma la lista aleatoria UNA vez: así se puede ir atrás y adelante
  void _barajar() {
    _ordenNormal = [for (final c in cola) c.ruta];
    final sonandoAhora = cancionActual;
    if (sonandoAhora != null) cola.removeAt(actual!);
    cola.shuffle(_azar);
    if (sonandoAhora != null) {
      cola.insert(0, sonandoAhora);
      actual = 0;
    }
  }

  // Vuelve al orden normal sin cortar lo que suena
  void _ordenar() {
    final sonandoAhora = cancionActual?.ruta;
    final lugar = {for (final (i, ruta) in _ordenNormal.indexed) ruta: i};
    // Las agregadas después de barajar van al final
    cola.sort((a, b) => (lugar[a.ruta] ?? lugar.length)
        .compareTo(lugar[b.ruta] ?? lugar.length));
    if (sonandoAhora != null) {
      actual = cola.indexWhere((c) => c.ruta == sonandoAhora);
    }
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
    if (aleatorio) _barajar();
    return true;
  }

  Future<void> playPausa() async {
    if (!await _esperarCarga()) return;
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
    final sig = (actual ?? -1) + 1;
    if (sig < total) return sig;
    if (porFin && repetir == Repetir.nada) return null;
    return 0;
  }

  Future<void> siguiente() async {
    if (!await _esperarCarga()) return;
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
    await cancionAnterior();
  }

  // Va a la anterior de la cola sin reiniciar la actual (al deslizar)
  Future<void> cancionAnterior() async {
    if (actual == null) return;
    final total = cola.length;
    await reproducir((actual! - 1 + total) % total);
  }

  // La que está [paso] lugares antes o después en la cola (null = no hay)
  Cancion? vecina(int paso) {
    final total = cola.length;
    if (actual == null || total < 2) return null;
    return cola[(actual! + paso + total) % total];
  }

  // ---------- A continuación ----------

  // Pone la canción justo después de la actual
  void reproducirDespues(Cancion c) => _encolar(c, despues: true);

  // La manda al final de la cola
  void agregarACola(Cancion c) => _encolar(c, despues: false);

  void _encolar(Cancion c, {required bool despues}) {
    if (!_asegurarCola() || c.ruta == cancionActual?.ruta) return;
    // Si ya estaba, se mueve: no aparece dos veces
    final i = cola.indexWhere((x) => x.ruta == c.ruta);
    if (i != -1) {
      cola.removeAt(i);
      if (actual != null && i < actual!) actual = actual! - 1;
    }
    cola.insert(
        despues ? (actual == null ? 0 : actual! + 1) : cola.length, c);
    notifyListeners();
  }

  Future<void> quitarDeCola(String ruta) async {
    final i = cola.indexWhere((c) => c.ruta == ruta);
    if (i == -1 || i == actual) return;
    await _quitarDeCola(i);
    notifyListeners();
  }

  // Solo mueve canciones que vienen después de la actual
  void moverEnCola(int de, int a) {
    if (de < 0 || de >= cola.length || de == actual) return;
    final c = cola.removeAt(de);
    cola.insert(a.clamp(0, cola.length), c);
    notifyListeners();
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

  void cambiarAnimarLetras(bool valor) {
    animarLetras = valor;
    _prefs?.setBool('animarLetras', valor);
    notifyListeners();
  }

  void cambiarMostrarLetras(bool valor) {
    mostrarLetras = valor;
    _prefs?.setBool('mostrarLetras', valor);
    notifyListeners();
  }

  void cambiarColoresDePortada(bool valor) {
    coloresDePortada = valor;
    _prefs?.setBool('coloresDePortada', valor);
    notifyListeners();
  }

  void cambiarRetrasoAudio(int ms) {
    retrasoAudio = ms.clamp(0, 1000);
    _prefs?.setInt('retrasoAudio', retrasoAudio);
    notifyListeners();
  }

  void cambiarAleatorio() {
    aleatorio = !aleatorio;
    if (aleatorio) {
      _barajar();
    } else {
      _ordenar();
    }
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
