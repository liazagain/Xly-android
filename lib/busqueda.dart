// =============================================================
//  BÚSQUEDA PRECISA (solo Dart, sin Flutter)
//  Limpia textos y puntúa los resultados de YouTube para elegir
//  la versión oficial ("Artista - Topic") y descartar subs en
//  español, fan videos, AMVs, covers, remixes, en vivo, etc.
// =============================================================

class InfoDescarga {
  const InfoDescarga({
    required this.titulo,
    required this.canal,
    required this.duracion,
    required this.miniatura,
    this.url,
    this.verificado = false,
  });

  final String titulo;
  final String canal;
  final int duracion; // segundos
  final String? miniatura;
  final String? url; // enlace exacto del video (lo da la búsqueda)
  final bool verificado; // canal con la insignia de verificado
}

// =============================================================
//  LIMPIEZA DE TEXTOS
// =============================================================

// Minúsculas, sin tildes ni signos, para comparar textos.
// Conserva letras y números de cualquier idioma (japonés, coreano...).
String normalizar(String texto) {
  const con = 'áàäâãåāéèëêēíìïîīóòöôõōøúùüûūñçýÿ';
  const sin = 'aaaaaaaeeeeeiiiiiooooooouuuuuncyy';
  var r = texto.toLowerCase();
  for (var i = 0; i < con.length; i++) {
    r = r.replaceAll(con[i], sin[i]);
  }
  return r
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

// Quita "(Official Video)", "[Lyrics]", etc.
final _ruidoTitulo = RegExp(
  r'\s*[\(\[][^\)\]]*\b(official|oficial|lyrics?|letra|v[ií]deo|audio|visuali[sz]er)\b[^\)\]]*[\)\]]',
  caseSensitive: false,
);

String limpiarTitulo(String titulo) {
  final limpio = titulo.replaceAll(_ruidoTitulo, '').trim();
  return limpio.isEmpty ? titulo.trim() : limpio;
}

// Título "de catálogo": sin (feat. X), sin "- Remastered 2011", etc.
// Sirve para buscar en los catálogos y en las letras.
String tituloBase(String titulo) {
  var t = limpiarTitulo(titulo);
  t = t.replaceAll(
    RegExp(
      r'\s*[\(\[][^\)\]]*\b(feat|ft|featuring|with|prod|remaster(ed)?|version|ver)\b[^\)\]]*[\)\]]',
      caseSensitive: false,
    ),
    '',
  );
  t = t.replaceAll(
    RegExp(
      r'\s+-\s+(\d{4}\s+)?(remaster(ed)?|single version|radio edit|mono|stereo).*$',
      caseSensitive: false,
    ),
    '',
  );
  t = t.replaceAll(
    RegExp(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false),
    '',
  );
  t = t.trim();
  return t.isEmpty ? titulo.trim() : t;
}

// "Artista - Topic" (canales automáticos de YouTube Music) -> "Artista".
// "ArtistaVEVO" -> "Artista".
String limpiarArtista(String canal) => canal
    .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '')
    .trim();

// "A, B feat. C" -> "A". (No parte en "&" porque hay dúos como "Simon & Garfunkel")
String artistaPrincipal(String artistas) {
  final primero = artistas
      .split(RegExp(r'\s*,\s*|\s+(?:feat\.?|ft\.?|featuring)\s+', caseSensitive: false))
      .first
      .trim();
  return primero.isEmpty ? artistas.trim() : primero;
}

// "Artista - Canción" -> (artista, canción). Si no tiene guion, null.
({String artista, String cancion})? separarArtistaCancion(String texto) {
  final partes = texto.replaceAll(RegExp(r'\s[–—]\s'), ' - ').split(' - ');
  if (partes.length < 2) return null;
  final artista = partes.first.trim();
  final cancion = partes.sublist(1).join(' - ').trim();
  if (artista.isEmpty || cancion.isEmpty) return null;
  return (artista: artista, cancion: cancion);
}

// Devuelve el enlace si el texto lo es; null si es una búsqueda por nombre
Uri? comoEnlace(String texto) {
  var t = texto.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  if (!t.contains('://')) {
    final conocido = RegExp(
      r'^(www\.|m\.|music\.)?(youtube\.com|youtu\.be|soundcloud\.com|bandcamp\.com)',
      caseSensitive: false,
    );
    if (!conocido.hasMatch(t)) return null;
    t = 'https://$t';
  }
  final uri = Uri.tryParse(t);
  if (uri == null || !uri.hasScheme || !uri.host.contains('.')) return null;
  return uri;
}

// Qué tan parecidos son dos textos (0 a 1), por palabras en común
double parecido(String a, String b) {
  final pa = normalizar(a).split(' ').where((p) => p.isNotEmpty).toSet();
  final pb = normalizar(b).split(' ').where((p) => p.isNotEmpty).toSet();
  if (pa.isEmpty || pb.isEmpty) return 0;
  final comunes = pa.intersection(pb).length;
  return comunes / (pa.length < pb.length ? pa.length : pb.length);
}

// =============================================================
//  ELEGIR EL MEJOR RESULTADO
// =============================================================

// Frases (ya normalizadas) que delatan una versión que NO es la oficial.
// Solo se penalizan si NO están en lo que pediste.
const _fuertes = [
  // fans, AMVs y subtítulos
  'amv', 'asmv', 'gmv', 'mmv', 'pmv', 'fanmade', 'fan made', 'fan edit',
  'fanedit', 'fan video', 'fanvid', 'fansub', 'fan sub', 'fan cover',
  'sub espanol', 'sub esp', 'sub spanish', 'spanish sub', 'esp sub',
  'sub eng', 'eng sub', 'english sub', 'subtitulado', 'subtitulada',
  'subtitulos', 'subtitles', 'traducido', 'traducida', 'traduccion',
  'translated', 'translation', 'romaji', 'kan rom', 'color coded',
  // versiones alteradas
  'sped up', 'speed up', 'slowed', 'nightcore', '8d', '16d', 'bass boosted',
  'reverb', 'mashup',
  // no son la canción original
  'cover', 'covered by', 'karaoke', 'tutorial', 'reaction', 'reacciona',
  '1 hour', '10 hours', 'extended loop',
];

const _medias = [
  'live', 'en vivo', 'concierto', 'concert', 'instrumental', 'remix', 'rmx',
  'acoustic', 'acustico', 'piano version', 'tv size', 'short ver',
  'short version', 'lyric video', 'lyrics video', 'demo', 'full album',
  'album completo', 'compilation', 'recopilacion', 'playlist', 'best of',
  'greatest hits', 'mix',
];

const _suaves = [
  'lyrics', 'lyric', 'letra', 'official video', 'video oficial',
  'official music video', 'music video',
];

// Palabras que delatan un canal de fans, subs o letras
const _canalesMalos = [
  'fan', 'fans', 'fansub', 'subs', 'subtitulos', 'traducciones', 'amv',
  'amvs', 'edits', 'nightcore', 'karaoke', 'covers', 'cover', 'lyrics',
  'letras', 'clips',
];

bool _tieneFrase(String textoNormalizado, String frase) =>
    ' $textoNormalizado '.contains(' $frase ');

typedef ResultadoElegido = ({InfoDescarga info, int puntos, bool oficial});

// Puntúa y elige el resultado que más se parece a lo que se pidió.
//  - artistas / cancion: lo que se busca (si se sabe)
//  - duracionRef: duración real de la canción en segundos (0 = no se sabe)
// "oficial" = canal "Artista - Topic", canal del propio artista o verificado.
List<ResultadoElegido> _puntuarResultados(
  List<InfoDescarga> resultados, {
  required String consulta,
  List<String> artistas = const [],
  String? cancion,
  int duracionRef = 0,
}) {
  final nConsulta = normalizar(consulta);
  final nCancion = normalizar(cancion ?? '');
  final nArtistas = [
    for (final a in artistas)
      if (normalizar(a).isNotEmpty) normalizar(a),
  ];
  // Todo lo que pediste: una palabra "mala" que esté aquí no se penaliza
  final referencia = '$nConsulta $nCancion ${nArtistas.join(' ')}';

  final puntuados = <ResultadoElegido>[];

  for (var i = 0; i < resultados.length; i++) {
    final r = resultados[i];
    final titulo = normalizar(r.titulo);
    final canal = normalizar(r.canal);
    var puntos = -2 * i; // YouTube ya los ordena por relevancia
    var oficial = false;

    // ---- ¿Es una fuente oficial? ----
    final esTopic = canal.endsWith(' topic') || canal == 'topic';
    if (esTopic) {
      puntos += 70;
      oficial = true;
      if (nArtistas.isNotEmpty) {
        final deQuien = canal.replaceAll(RegExp(r'\s*topic$'), '').trim();
        final coincide = nArtistas.any(
          (a) => deQuien == a || deQuien.contains(a) || a.contains(deQuien),
        );
        puntos += coincide ? 25 : -50; // Topic de otro artista = es un cover
      }
    } else {
      final delArtista = nArtistas.any(
        (a) => canal == a || canal == '$a official' || canal == '${a}vevo' ||
            canal == '$a vevo',
      );
      if (delArtista) {
        puntos += 30;
        oficial = true;
      } else if (canal.contains('vevo')) {
        puntos += 12;
      }
      if (r.verificado && nArtistas.any((a) => canal.contains(a))) {
        puntos += 20;
        oficial = true;
      }
    }

    // ---- ¿Es la canción y el artista que se pidió? ----
    if (nCancion.isNotEmpty || nArtistas.isNotEmpty) {
      if (nCancion.isNotEmpty) {
        if (_tieneFrase(titulo, nCancion)) {
          puntos += 35;
        } else if (titulo.contains(nCancion)) {
          puntos += 25;
        } else {
          final palabras =
              nCancion.split(' ').where((p) => p.length > 1).toList();
          if (palabras.isNotEmpty) {
            final presentes = palabras.where(titulo.contains).length;
            puntos += (30 * presentes / palabras.length).round() - 25;
          }
        }
        // Título limpio (solo canción, o "artista canción")
        if (titulo == nCancion ||
            nArtistas.any(
              (a) => titulo == '$a $nCancion' || titulo == '$nCancion $a',
            )) {
          puntos += 15;
        }
      }
      if (nArtistas.isNotEmpty) {
        if (nArtistas.any((a) => titulo.contains(a) || canal.contains(a))) {
          puntos += 25;
        } else {
          puntos -= 20;
        }
      }
    } else {
      for (final palabra in nConsulta.split(' ')) {
        if (palabra.length > 1 &&
            (titulo.contains(palabra) || canal.contains(palabra))) {
          puntos += 6;
        }
      }
    }

    if (_tieneFrase(titulo, 'official audio') ||
        _tieneFrase(titulo, 'audio oficial')) {
      puntos += 8;
    }

    // ---- versiones que no son la oficial ----
    for (final mala in _fuertes) {
      if (_tieneFrase(titulo, mala) && !_tieneFrase(referencia, mala)) {
        puntos -= 90;
      }
    }
    for (final mala in _medias) {
      if (_tieneFrase(titulo, mala) && !_tieneFrase(referencia, mala)) {
        puntos -= 40;
      }
    }
    for (final mala in _suaves) {
      if (_tieneFrase(titulo, mala) && !_tieneFrase(referencia, mala)) {
        puntos -= 8;
      }
    }
    if (_canalesMalos.any((m) => _tieneFrase(canal, m) && !_tieneFrase(referencia, m))) {
      puntos -= 60;
      oficial = false;
    }

    // ---- duración ----
    if (duracionRef > 0 && r.duracion > 0) {
      final d = (r.duracion - duracionRef).abs();
      if (d <= 2) {
        puntos += 45;
      } else if (d <= 5) {
        puntos += 30;
      } else if (d <= 10) {
        puntos += 8;
      } else if (d <= 20) {
        puntos -= 25;
      } else if (d <= 45) {
        puntos -= 60;
      } else {
        puntos -= 90;
      }
    } else {
      if (r.duracion > 900) puntos -= 40; // recopilaciones y mezclas
      if (r.duracion > 0 && r.duracion < 30) puntos -= 30;
    }

    puntuados.add((info: r, puntos: puntos, oficial: oficial));
  }
  return puntuados;
}

ResultadoElegido elegirResultado(
  List<InfoDescarga> resultados, {
  required String consulta,
  List<String> artistas = const [],
  String? cancion,
  int duracionRef = 0,
}) {
  final todos = rankingResultados(
    resultados,
    consulta: consulta,
    artistas: artistas,
    cancion: cancion,
    duracionRef: duracionRef,
  );
  return todos.first;
}

// Todos los resultados del mejor al peor (a igual puntaje, el que YouTube
// puso primero). El primero es siempre el que elige elegirResultado.
List<ResultadoElegido> rankingResultados(
  List<InfoDescarga> resultados, {
  required String consulta,
  List<String> artistas = const [],
  String? cancion,
  int duracionRef = 0,
}) {
  final puntuados = _puntuarResultados(
    resultados,
    consulta: consulta,
    artistas: artistas,
    cancion: cancion,
    duracionRef: duracionRef,
  );
  final orden = List<int>.generate(puntuados.length, (i) => i)
    ..sort((a, b) {
      final c = puntuados[b].puntos.compareTo(puntuados[a].puntos);
      return c != 0 ? c : a.compareTo(b);
    });
  return [for (final i in orden) puntuados[i]];
}

// Junta listas de resultados sin repetir el mismo video
List<InfoDescarga> unirResultados(Iterable<List<InfoDescarga>> listas) {
  final vistos = <String>{};
  final unidos = <InfoDescarga>[];
  for (final lista in listas) {
    for (final r in lista) {
      final clave = r.url ?? '${r.titulo}|${r.canal}';
      if (vistos.add(clave)) unidos.add(r);
    }
  }
  return unidos;
}
