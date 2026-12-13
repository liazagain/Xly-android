import 'dart:convert';

import 'package:http/http.dart' as http;

import 'busqueda.dart';

// =============================================================
//  LETRAS SINCRONIZADAS (LRCLIB: gratis, sin cuenta)
//  https://lrclib.net
//
//  Antes se buscaba con el título del video tal cual ("Artista -
//  Canción (Sub Español)") y se exigía que durara casi lo mismo que
//  el video. Ahora se prueban varias combinaciones de título y
//  artista (limpios), y se comprueba que la letra encontrada sea de
//  la misma canción antes de usarla.
// =============================================================

bool _tieneSincronizada(dynamic r) =>
    r is Map && (r['syncedLyrics'] as String?)?.trim().isNotEmpty == true;

// ¿Son el mismo título? (igual, uno dentro del otro, o casi las mismas palabras)
bool _mismoTitulo(String a, String b) {
  final na = normalizar(tituloBase(a));
  final nb = normalizar(tituloBase(b));
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  final corto = na.length < nb.length ? na : nb;
  final largo = na.length < nb.length ? nb : na;
  if (largo.contains(corto) && corto.length / largo.length >= 0.6) return true;
  final pa = na.split(' ').toSet();
  final pb = nb.split(' ').toSet();
  final union = pa.union(pb).length;
  return union > 0 && pa.intersection(pb).length / union >= 0.8;
}

// ¿Es el mismo artista? Acepta "A" dentro de "A, B" y al revés.
bool _mismoArtista(String a, String b) {
  final na = normalizar(a);
  final nb = normalizar(b);
  if (na.isEmpty || nb.isEmpty) return false;
  return na == nb || na.contains(nb) || nb.contains(na) || parecido(na, nb) >= 0.6;
}

// Entre los resultados de LRCLIB, elige la letra que de verdad es de la
// canción. tolerancia = segundos de diferencia que se aceptan en la duración.
Map<String, dynamic>? elegirLetra(
  List<dynamic> resultados, {
  required List<String> titulos,
  required List<String> artistas,
  required int duracion,
  int tolerancia = 6,
}) {
  Map<String, dynamic>? mejor;
  var mejorDiferencia = 1 << 30;
  var mejorExacto = false;
  for (final r in resultados) {
    if (!_tieneSincronizada(r)) continue;
    final datos = (r as Map).cast<String, dynamic>();
    final nombre = (datos['trackName'] ?? datos['name'] ?? '') as String;
    final artista = (datos['artistName'] ?? '') as String;
    if (!titulos.any((t) => _mismoTitulo(t, nombre))) continue;
    if (artistas.isNotEmpty && !artistas.any((a) => _mismoArtista(a, artista))) {
      continue;
    }
    final duraLetra = (datos['duration'] as num?)?.round() ?? 0;
    var diferencia = 0;
    if (duracion > 0 && duraLetra > 0) {
      diferencia = (duraLetra - duracion).abs();
      if (diferencia > tolerancia) continue;
    }
    final exacto = titulos.any((t) => normalizar(tituloBase(t)) == normalizar(tituloBase(nombre)));
    if (diferencia < mejorDiferencia ||
        (diferencia == mejorDiferencia && exacto && !mejorExacto)) {
      mejor = datos;
      mejorDiferencia = diferencia;
      mejorExacto = exacto;
    }
  }
  return mejor;
}

// Devuelve el texto .lrc o null si no encontró una letra que coincida.
//  - titulos / artistas: candidatos, el mejor primero (los del catálogo si se
//    tienen; si no, los del archivo y los del video, ya limpios)
//  - album: ayuda a LRCLIB a dar con la grabación exacta (puede ir vacío)
//  - duracion: segundos de la canción real (0 = no se sabe)
Future<String?> buscarLetraSincronizada({
  required List<String> titulos,
  required List<String> artistas,
  String album = '',
  required int duracion,
}) async {
  titulos = _unicos(titulos);
  artistas = _unicos(
    artistas.where((a) => a.trim().isNotEmpty && a != 'Artista desconocido'),
  );
  if (titulos.isEmpty) return null;

  final cliente = http.Client();
  final consultadas = <String>{};
  try {
    Future<dynamic> pedir(String ruta, Map<String, String> consulta) async {
      final clave = '$ruta?${consulta.entries.map((e) => '${e.key}=${e.value}').join('&')}';
      if (!consultadas.add(clave)) return null;
      try {
        final respuesta = await cliente.get(
          Uri.https('lrclib.net', ruta, consulta),
          headers: {
            // LRCLIB pide identificar la app
            'User-Agent': 'Xly (https://github.com/liazagain/Xly-android)',
          },
        ).timeout(const Duration(seconds: 10));
        if (respuesta.statusCode != 200) return null;
        return jsonDecode(utf8.decode(respuesta.bodyBytes));
      } catch (_) {
        return null; // un intento que falla no debe tumbar los demás
      }
    }

    String? sincronizada(Map<String, dynamic>? r) =>
        r?['syncedLyrics'] as String?;

    // Pares (título, artista) en orden de confianza, máximo 4
    final pares = <({String titulo, String artista})>[];
    for (final t in titulos.take(2)) {
      if (artistas.isEmpty) {
        pares.add((titulo: t, artista: ''));
      } else {
        for (final a in artistas.take(2)) {
          pares.add((titulo: t, artista: a));
        }
      }
    }
    final candidatos = pares.take(4).toList();

    // 1) Coincidencia exacta de grabación (necesita álbum y duración)
    if (album.trim().isNotEmpty && duracion > 0 && artistas.isNotEmpty) {
      for (final p in candidatos.take(2)) {
        final dato = await pedir('/api/get', {
          'track_name': p.titulo,
          'artist_name': p.artista,
          'album_name': album,
          'duration': '$duracion',
        });
        if (dato is Map<String, dynamic> && _tieneSincronizada(dato)) {
          final elegida = elegirLetra([dato],
              titulos: titulos, artistas: artistas, duracion: duracion);
          if (elegida != null) return sincronizada(elegida);
        }
      }
    }

    // 2) Búsqueda por título + artista
    for (final p in candidatos) {
      final lista = await pedir('/api/search', {
        'track_name': p.titulo,
        if (p.artista.isNotEmpty) 'artist_name': p.artista,
      });
      if (lista is List) {
        final elegida = elegirLetra(lista,
            titulos: titulos, artistas: artistas, duracion: duracion);
        if (elegida != null) return sincronizada(elegida);
      }
    }

    // 3) Búsqueda libre "artista título"
    final libre = artistas.isEmpty
        ? titulos.first
        : '${artistas.first} ${titulos.first}';
    final lista = await pedir('/api/search', {'q': libre});
    if (lista is List) {
      final elegida = elegirLetra(lista,
          titulos: titulos, artistas: artistas, duracion: duracion);
      if (elegida != null) return sincronizada(elegida);
    }
    return null;
  } finally {
    cliente.close();
  }
}

List<String> _unicos(Iterable<String> textos) {
  final vistos = <String>{};
  return [
    for (final t in textos)
      if (t.trim().isNotEmpty && vistos.add(normalizar(t))) t.trim(),
  ];
}
