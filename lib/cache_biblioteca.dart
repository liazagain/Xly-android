import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import 'modelo.dart';

// =============================================================
//  CACHÉ DE LA BIBLIOTECA: leer etiquetas y portada de cada archivo
//  es lo lento al abrir la app. Se guarda lo leído y solo se vuelve
//  a leer una canción si su archivo cambió (tamaño o fecha).
// =============================================================

// Súbelo si cambia la forma de leer las etiquetas: descarta la caché
const _versionCache = 1;

Future<List<Cancion>> leerConCache(List<String> rutas) async {
  try {
    final base = await getApplicationSupportDirectory();
    return await _enSegundoPlano(rutas, '${base.path}/cache_biblioteca');
  } catch (_) {
    return leerEnSegundoPlano(rutas); // sin caché, como antes
  }
}

// Función aparte: así al otro hilo solo viajan las rutas
Future<List<Cancion>> _enSegundoPlano(List<String> rutas, String carpeta) =>
    Isolate.run(() => _leer(rutas, carpeta));

List<Cancion> _leer(List<String> rutas, String carpeta) {
  final portadas = Directory('$carpeta/portadas')..createSync(recursive: true);
  final indice = File('$carpeta/indice.json');

  var guardado = <String, dynamic>{};
  try {
    final json = jsonDecode(indice.readAsStringSync()) as Map<String, dynamic>;
    if (json['version'] == _versionCache) {
      guardado = json['canciones'] as Map<String, dynamic>;
    }
  } catch (_) {} // primera vez o índice dañado

  final nuevo = <String, dynamic>{};
  final enUso = <String>{};
  final canciones = <Cancion>[];
  var cambio = false;

  for (final ruta in rutas) {
    final dato = File(ruta).statSync();
    final firma = '${dato.size}_${dato.modified.millisecondsSinceEpoch}';
    final viejo = guardado[ruta] as Map<String, dynamic>?;

    if (viejo != null && viejo['firma'] == firma) {
      try {
        final nombre = viejo['portada'] as String?;
        final cancion = Cancion(
          ruta: ruta,
          titulo: viejo['titulo'] as String,
          artista: viejo['artista'] as String,
          album: viejo['album'] as String,
          duracion: viejo['duracion'] as int,
          portada: nombre == null
              ? null
              : File('${portadas.path}/$nombre').readAsBytesSync(),
          letra: buscarLrcJunto(ruta), // la letra siempre se lee al momento
        );
        canciones.add(cancion);
        nuevo[ruta] = viejo;
        if (nombre != null) enUso.add(nombre);
        continue;
      } catch (_) {} // falta la portada: se vuelve a leer
    }

    final c = leerCancion(ruta);
    canciones.add(c);
    cambio = true;
    String? nombre;
    try {
      if (c.portada != null) {
        nombre = '${_huellaRuta(ruta)}_$firma';
        File('${portadas.path}/$nombre').writeAsBytesSync(c.portada!);
        enUso.add(nombre);
      }
      nuevo[ruta] = {
        'firma': firma,
        'titulo': c.titulo,
        'artista': c.artista,
        'album': c.album,
        'duracion': c.duracion,
        'portada': nombre,
      };
    } catch (_) {} // sin espacio: esa canción se leerá la próxima vez
  }

  if (cambio || nuevo.length != guardado.length) {
    try {
      final temporal = File('${indice.path}.tmp')
        ..writeAsStringSync(
            jsonEncode({'version': _versionCache, 'canciones': nuevo}),
            flush: true);
      temporal.renameSync(indice.path);
      // Portadas de canciones que ya no están o cambiaron
      for (final f in portadas.listSync().whereType<File>()) {
        if (!enUso.contains(f.uri.pathSegments.last)) f.deleteSync();
      }
    } catch (_) {}
  }
  return canciones;
}

// Nombre corto y estable para el archivo de la portada (FNV-1a)
String _huellaRuta(String ruta) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(ruta)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}
