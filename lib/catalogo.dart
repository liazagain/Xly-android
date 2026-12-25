import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'busqueda.dart';
import 'tolerante.dart';

// =============================================================
//  CATÁLOGO DE MÚSICA: nombre, artista, álbum y portada exactos
//  No pide claves ni cuentas. Usa dos buscadores públicos:
//    1) Deezer: el principal (portada de 1000x1000)
//    2) iTunes (Apple): el respaldo si Deezer no la encuentra
//       (portada de 600x600, admite unas 20 búsquedas por minuto)
// =============================================================

class PistaCatalogo {
  const PistaCatalogo({
    required this.titulo,
    required this.artistas,
    required this.album,
    required this.duracion,
    required this.portadaUrl,
    required this.fuente,
  });

  final String titulo;
  final List<String> artistas;
  final String album;
  final int duracion; // segundos
  final String? portadaUrl;
  final String fuente; // 'Deezer' o 'iTunes' (para avisar en pantalla)

  String get artista => artistas.isEmpty ? '' : artistas.first;
  String get artistasJuntos => artistas.join(', ');
}

// Palabras que delatan pistas que no son la original
const _versionesRaras = [
  'live', 'remix', 'karaoke', 'instrumental', 'cover', 'sped up', 'slowed',
  'acoustic', 'nightcore', 'reverb', '8d', 'demo', 'mix',
];
// Álbumes de tributo / karaoke que los catálogos llenan de copias
const _albumesRaros = [
  'karaoke', 'tribute', 'made famous', 'originally performed', 'lullaby',
  'lullabies', 'cover', 'covers', 'workout',
];

bool _frase(String texto, String frase) => ' $texto '.contains(' $frase ');

// Elige, entre los resultados de un catálogo, la pista que de verdad es.
// estricto: se usa cuando el usuario pegó un enlace (no se quiere cambiar
// su canción por otra): exige que la duración coincida.
PistaCatalogo? elegirPista(
  List<PistaCatalogo> pistas, {
  String? artista,
  String? cancion,
  String? consulta,
  int duracionRef = 0,
  bool estricto = false,
}) {
  final nCancion = normalizar(tituloBase(cancion ?? ''));
  final nArtista = normalizar(artista ?? '');
  final nConsulta = normalizar(consulta ?? '');

  PistaCatalogo? mejor;
  var mejorPuntos = -1 << 30;
  for (var i = 0; i < pistas.length; i++) {
    final pista = pistas[i];
    if (pista.titulo.isEmpty || pista.portadaUrl == null) {
      continue;
    }
    final puntos = _puntuar(pista, i,
        nCancion: nCancion,
        nArtista: nArtista,
        nConsulta: nConsulta,
        duracionRef: duracionRef,
        estricto: estricto);

    if (puntos > mejorPuntos) {
      mejorPuntos = puntos;
      mejor = pista;
    }
  }
  final minimo = estricto ? 90 : 60;
  final sabeAlgo = nCancion.isNotEmpty || nArtista.isNotEmpty;
  return (mejor != null && (mejorPuntos >= minimo || (!sabeAlgo && mejorPuntos >= 25)))
      ? mejor
      : null;
}

// Qué tanto se parece una pista a lo pedido (i = posición en la búsqueda)
int _puntuar(
  PistaCatalogo pista,
  int i, {
  required String nCancion,
  required String nArtista,
  required String nConsulta,
  int duracionRef = 0,
  bool estricto = false,
}) {
  final referencia = '$nConsulta $nCancion $nArtista';
  final titulo = normalizar(tituloBase(pista.titulo));
  final artistas = pista.artistas.map(normalizar).toList();
  final album = normalizar(pista.album);
  var puntos = -i;

  if (nCancion.isNotEmpty) {
    if (titulo == nCancion) {
      puntos += 60;
    } else if (titulo.contains(nCancion) || nCancion.contains(titulo)) {
      puntos += 35;
    } else {
      puntos += (40 * parecido(titulo, nCancion)).round() - 20;
    }
  }
  if (nArtista.isNotEmpty) {
    if (artistas.any((a) => a == nArtista)) {
      puntos += 40;
    } else if (artistas.any((a) => a.contains(nArtista) || nArtista.contains(a))) {
      puntos += 25;
    } else {
      puntos -= 40;
    }
  }
  if (nCancion.isEmpty && nArtista.isEmpty && nConsulta.isNotEmpty) {
    // Texto libre: cuántas palabras de lo escrito aparecen en artista + título
    final todo = '$titulo ${artistas.join(' ')}';
    puntos += (100 * parecido(nConsulta, todo)).round() - 40;
  }
  if (duracionRef > 0 && pista.duracion > 0) {
    final d = (pista.duracion - duracionRef).abs();
    if (d <= 3) {
      puntos += 30;
    } else if (d <= 8) {
      puntos += 10;
    } else {
      puntos -= estricto ? 200 : 20;
    }
  }
  for (final rara in _versionesRaras) {
    if (_frase(titulo, rara) && !_frase(referencia, rara)) puntos -= 40;
  }
  for (final rara in _albumesRaros) {
    if (_frase(album, rara) && !_frase(referencia, rara)) puntos -= 60;
  }
  return puntos;
}

// Las [cantidad] pistas más parecidas a lo pedido, sin canciones repetidas
// (la misma canción suele salir en el single, el álbum, recopilaciones...).
// Las usa "Elegir antes de descargar".
List<PistaCatalogo> mejoresPistas(
  List<PistaCatalogo> pistas, {
  String? artista,
  String? cancion,
  required String consulta,
  int cantidad = 3,
}) {
  final nCancion = normalizar(tituloBase(cancion ?? ''));
  final nArtista = normalizar(artista ?? '');
  final nConsulta = normalizar(consulta);

  final puntuadas = <({PistaCatalogo pista, int puntos, int orden})>[];
  for (var i = 0; i < pistas.length; i++) {
    final p = pistas[i];
    if (p.titulo.isEmpty || p.portadaUrl == null) continue;
    // Fuera lo que no comparte casi ninguna palabra con lo escrito
    // (perdonando errores de escritura: esto solo arma las opciones a elegir)
    final todo = '${p.titulo} ${p.artistasJuntos}';
    if (parecido(nConsulta, todo) < 0.5 &&
        Consulta(consulta).nota(palabrasTolerantes(todo)) < 0.6) {
      continue;
    }
    // Si escribiste el nombre de la canción, el título tiene que parecerse
    if (nCancion.isNotEmpty && parecido(nCancion, tituloBase(p.titulo)) < 0.5) continue;
    puntuadas.add((
      pista: p,
      puntos: _puntuar(p, i,
          nCancion: nCancion, nArtista: nArtista, nConsulta: nConsulta),
      orden: i,
    ));
  }
  puntuadas.sort((a, b) => a.puntos != b.puntos
      ? b.puntos.compareTo(a.puntos)
      : a.orden.compareTo(b.orden));

  final vistas = <String>{};
  return puntuadas
      .map((e) => e.pista)
      .where((p) => vistas.add(
          '${normalizar(tituloBase(p.titulo))}|${normalizar(p.artista)}'))
      .take(cantidad)
      .toList();
}

// Traduce un resultado de Deezer a PistaCatalogo
PistaCatalogo _deDeezer(Map<String, dynamic> item) {
  final album = (item['album'] as Map?) ?? const {};
  final artista = ((item['artist'] as Map?)?['name'] as String?) ?? '';
  return PistaCatalogo(
    titulo: (item['title'] as String?) ?? '',
    artistas: [if (artista.isNotEmpty) artista],
    album: (album['title'] as String?) ?? '',
    duracion: (item['duration'] as num?)?.toInt() ?? 0, // ya viene en segundos
    portadaUrl: (album['cover_xl'] ?? album['cover_big']) as String?,
    fuente: 'Deezer',
  );
}

// Traduce un resultado de iTunes a PistaCatalogo
PistaCatalogo _deItunes(Map<String, dynamic> item) {
  final artista = (item['artistName'] as String?) ?? '';
  return PistaCatalogo(
    titulo: (item['trackName'] as String?) ?? '',
    artistas: [if (artista.isNotEmpty) artista],
    album: (item['collectionName'] as String?) ?? '',
    duracion: (((item['trackTimeMillis'] as num?) ?? 0) / 1000).round(),
    // Apple da la miniatura de 100x100: cambiando el nombre se pide más grande
    portadaUrl: (item['artworkUrl100'] as String?)
        ?.replaceAll('100x100bb', '600x600bb'),
    fuente: 'iTunes',
  );
}

class Catalogo {
  Catalogo._();
  static final Catalogo instancia = Catalogo._();

  // Último problema (para avisar en pantalla: sin internet, demasiadas búsquedas...)
  String? ultimoError;

  // Cuándo se puede hacer la próxima búsqueda en iTunes
  DateTime _turnoItunes = DateTime.fromMillisecondsSinceEpoch(0);

  Future<Map<String, dynamic>?> _pedirJson(http.Client cliente, Uri uri) async {
    final respuesta =
        await cliente.get(uri).timeout(const Duration(seconds: 10));
    if (respuesta.statusCode != 200) {
      ultimoError = respuesta.statusCode == 403 || respuesta.statusCode == 429
          ? 'El buscador de portadas pide esperar un poco'
          : 'El buscador de portadas respondió ${respuesta.statusCode}';
      return null;
    }
    return jsonDecode(utf8.decode(respuesta.bodyBytes)) as Map<String, dynamic>;
  }

  Future<List<PistaCatalogo>> _buscarDeezer(http.Client cliente, String q) async {
    final uri = Uri.https('api.deezer.com', '/search', {'q': q, 'limit': '15'});
    for (var intento = 0; intento < 2; intento++) {
      final datos = await _pedirJson(cliente, uri);
      if (datos == null) return const [];
      // Deezer avisa los errores dentro de una respuesta 200.
      // Código 4 = demasiadas búsquedas seguidas: se espera y se reintenta.
      final error = datos['error'] as Map?;
      if (error != null) {
        if (error['code'] == 4 && intento == 0) {
          await Future<void>.delayed(const Duration(seconds: 5));
          continue;
        }
        ultimoError = 'El buscador de portadas pide esperar un poco';
        return const [];
      }
      return [
        for (final i in (datos['data'] as List? ?? const []))
          _deDeezer((i as Map).cast<String, dynamic>()),
      ];
    }
    return const [];
  }

  Future<List<PistaCatalogo>> _buscarItunes(http.Client cliente, String q) async {
    // Apple limita las búsquedas, así que se hacen en fila, una cada 3 segundos
    final ahora = DateTime.now();
    final turno = _turnoItunes.isAfter(ahora) ? _turnoItunes : ahora;
    _turnoItunes = turno.add(const Duration(seconds: 3));
    await Future<void>.delayed(turno.difference(ahora));

    final datos = await _pedirJson(
      cliente,
      Uri.https('itunes.apple.com', '/search', {
        'term': q,
        'media': 'music',
        'entity': 'song',
        'limit': '15',
      }),
    );
    if (datos == null) return const [];
    return [
      for (final i in (datos['results'] as List? ?? const []))
        _deItunes((i as Map).cast<String, dynamic>()),
    ];
  }

  // Busca la pista exacta. Si no hay coincidencia segura devuelve null
  // (la descarga sigue con los datos de YouTube).
  Future<PistaCatalogo?> buscarPista({
    String? artista,
    String? cancion,
    String? texto,
    int duracionRef = 0,
    bool estricto = false,
  }) async {
    String limpio(String s) => s.replaceAll('"', ' ').trim();

    final libre = artista != null && cancion != null
        ? '${limpio(artista)} ${limpio(tituloBase(cancion))}'
        : limpio(texto ?? cancion ?? '');
    if (libre.isEmpty) return null;

    PistaCatalogo? elegir(List<PistaCatalogo> pistas) => elegirPista(
          pistas,
          artista: artista,
          cancion: cancion,
          consulta: texto ?? '${artista ?? ''} ${cancion ?? ''}',
          duracionRef: duracionRef,
          estricto: estricto,
        );

    final cliente = http.Client();
    ultimoError = null;
    try {
      // 1) Deezer, primero la búsqueda exacta y luego la libre
      try {
        final consultas = [
          if (artista != null && cancion != null)
            'artist:"${limpio(artista)}" track:"${limpio(tituloBase(cancion))}"',
          libre,
        ];
        for (final q in consultas) {
          final pista = elegir(await _buscarDeezer(cliente, q));
          if (pista != null) return pista;
        }
      } catch (_) {
        ultimoError = 'No se pudo conectar para buscar la portada';
      }
      // 2) iTunes de respaldo (también si Deezer falló)
      try {
        return elegir(await _buscarItunes(cliente, libre));
      } catch (_) {
        ultimoError = 'No se pudo conectar para buscar la portada';
        return null;
      }
    } finally {
      cliente.close();
    }
  }

  // Hasta [cantidad] canciones parecidas, para que la persona elija.
  // Lista vacía si no hay ninguna o no hay conexión.
  Future<List<PistaCatalogo>> buscarOpciones({
    String? artista,
    String? cancion,
    required String texto,
    int cantidad = 3,
  }) async {
    String limpio(String s) => s.replaceAll('"', ' ').trim();

    final libre = artista != null && cancion != null
        ? '${limpio(artista)} ${limpio(tituloBase(cancion))}'
        : limpio(texto);
    if (libre.isEmpty) return const [];

    final encontradas = <PistaCatalogo>[];
    List<PistaCatalogo> mejores() => mejoresPistas(
          encontradas,
          artista: artista,
          cancion: cancion,
          consulta: libre,
          cantidad: cantidad,
        );

    final cliente = http.Client();
    ultimoError = null;
    try {
      try {
        if (artista != null && cancion != null) {
          encontradas.addAll(await _buscarDeezer(cliente,
              'artist:"${limpio(artista)}" track:"${limpio(tituloBase(cancion))}"'));
        }
        encontradas.addAll(await _buscarDeezer(cliente, libre));
      } catch (_) {
        ultimoError = 'No se pudo conectar para buscar la portada';
      }
      // iTunes solo si Deezer no juntó suficientes
      if (mejores().length < cantidad) {
        try {
          encontradas.addAll(await _buscarItunes(cliente, libre));
        } catch (_) {
          ultimoError = 'No se pudo conectar para buscar la portada';
        }
      }
      return mejores();
    } finally {
      cliente.close();
    }
  }

  // Baja la imagen de la portada (JPEG). null si falla.
  Future<Uint8List?> descargarPortada(String url) async {
    final cliente = http.Client();
    try {
      final respuesta =
          await cliente.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
      if (respuesta.statusCode != 200 || respuesta.bodyBytes.length < 1000) {
        return null;
      }
      return respuesta.bodyBytes;
    } catch (_) {
      return null;
    } finally {
      cliente.close();
    }
  }
}
