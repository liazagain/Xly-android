// =============================================================
//  COINCIDENCIA ENTRE CANCIONES (solo Dart, sin Flutter)
//  Dice en % qué tan probable es que dos canciones sean LA MISMA,
//  aunque el título traiga "Official Video", "Fan Video", "Lyrics"...
//  En vivo, remix, cover e instrumental son canciones distintas.
// =============================================================

import 'busqueda.dart';

const umbralRepetida = 70; // desde aquí se pide elegir una
const umbralSegura = 98; // desde aquí no se ofrece "son distintas"

// Lo que se compara de una canción, ya limpio
class Huella {
  const Huella({
    required this.titulo,
    required this.artistas,
    required this.versiones,
    required this.numeros,
    this.duracion = 0,
    this.tamano = 0,
    this.deducido = false,
    this.palabrasArtista = const {},
  });

  final String titulo; // normalizado y sin adornos
  final Set<String> artistas; // normalizados y sin espacios; vacío = no se sabe
  final Set<String> versiones; // live, remix, cover, instrumental...
  final Set<String> numeros; // "Parte 2" no es lo mismo que "Parte 1"
  final int duracion; // segundos (0 = no se sabe)
  final int tamano; // bytes (0 = no se sabe)
  final bool deducido; // el artista salió de "A - B" en el título

  Set<String> get palabras =>
      titulo.split(' ').where((p) => p.isNotEmpty).toSet();

  final Set<String> palabrasArtista;

  Set<String> get todasLasPalabras => {...palabras, ...palabrasArtista};
}

// Versiones que hacen que sea OTRA canción.
// Las primeras se reconocen en cualquier parte del título.
final _versionesEnCualquierParte = <String, RegExp>{
  'sped up': RegExp(r'\b(sped up|speed up|nightcore)\b'),
  'slowed': RegExp(r'\b(slowed|reverb)\b'),
  'instrumental': RegExp(r'\b(instrumental|karaoke)\b'),
  '8d': RegExp(r'\b(8d|16d)\b'),
  'mashup': RegExp(r'\bmashup\b'),
  'bass': RegExp(r'\bbass boosted\b'),
};

// Estas son palabras normales ("Live and Let Die"), así que solo cuentan entre
// paréntesis, después de " - " o "|", o al final del título.
final _versionesEnAnexo = <String, RegExp>{
  'live': RegExp(r'\b(live|en vivo|en directo|concierto)\b'),
  'acoustic': RegExp(r'\b(acoustic|acustico|acustica|unplugged)\b'),
  'remix': RegExp(r'\b(remix|rmx|mix)\b'),
  'cover': RegExp(r'\b(cover|covered by)\b'),
  'demo': RegExp(r'\bdemo\b'),
  'piano': RegExp(r'\bpiano\b'),
};

final _versionAlFinal = <String, RegExp>{
  'live': RegExp(r' (en vivo|en directo)$'),
  'acoustic': RegExp(r' (acoustic|acustico)( version)?$'),
  'remix': RegExp(r' (remix|rmx)$'),
  'cover': RegExp(r' cover$'),
};

// Adornos que NO cambian la canción
final _adorno = RegExp(
  r'\b(official|oficial|lyrics?|letra|video|audio|visuali[sz]er|fan ?made|fan|'
  r'hd|hq|4k|mv|sub|subs|subtitulado|subtitulada|color coded|remaster(ed)?|'
  r'feat|ft|featuring|prod|version|ver|full|clip)\b',
);

// Adornos sueltos al final del título, sin paréntesis
final _adornoAlFinal = RegExp(
  r' (official (music |lyric )?(video|audio|visualizer)|official mv|'
  r'(video|audio) oficial|lyrics? video|video lyrics?|fan ?(made )?(video|mv)|'
  r'music video|with lyrics|con letra|official|oficial|lyrics|letra|hd|hq|4k)$',
);

final _parentesis = RegExp(r'[\(\[\{【「（]([^\)\]\}】」）]*)[\)\]\}】」）]');

bool artistaDesconocido(String artista) {
  final a = artista.trim().toLowerCase();
  return a.isEmpty || a == 'artista desconocido' || a == '<unknown>';
}

String _pegado(String texto) => normalizar(texto).replaceAll(' ', '');

// Todos los nombres de artista que trae un texto, para comparar
Set<String> artistasDe(String artista) {
  if (artistaDesconocido(artista)) return const {};
  final limpio = limpiarArtista(artista)
      .replaceAll(RegExp(r'\s+official$', caseSensitive: false), '');
  return {
    _pegado(limpio),
    for (final parte in limpio.split(
      RegExp(
        r'\s*[,;/]\s*|\s+(?:feat\.?|ft\.?|featuring|x|&|y)\s+',
        caseSensitive: false,
      ),
    ))
      _pegado(limpiarArtista(parte)),
  }..remove('');
}

Huella huella({
  required String titulo,
  required String artista,
  int duracion = 0,
  int tamano = 0,
}) {
  var texto = titulo
      .replaceAll(RegExp(r'\s[–—]\s'), ' - ')
      .replaceAll('_', ' ');
  final versiones = <String>{};

  void buscarVersiones(String trozo, Map<String, RegExp> reglas) {
    final n = normalizar(trozo);
    reglas.forEach((nombre, regla) {
      if (regla.hasMatch(n)) versiones.add(nombre);
    });
  }

  buscarVersiones(texto, _versionesEnCualquierParte);

  // Paréntesis y corchetes: fuera los adornos y las versiones (ya anotadas)
  texto = texto.replaceAllMapped(_parentesis, (m) {
    final dentro = m[1]!;
    buscarVersiones(dentro, _versionesEnAnexo);
    final n = normalizar(dentro);
    final esVersion =
        _versionesEnAnexo.values.any((r) => r.hasMatch(n)) ||
        _versionesEnCualquierParte.values.any((r) => r.hasMatch(n));
    return (esVersion || _adorno.hasMatch(n) || n.isEmpty) ? ' ' : ' $dentro ';
  });

  // "Canción | Lyrics", "Canción - Official Video", "Canción - En vivo"
  final partes = <String>[];
  for (final (i, parte) in texto.split(RegExp(r'\s+-\s+|\s*\|\s*')).indexed) {
    if (i > 0) {
      buscarVersiones(parte, _versionesEnAnexo);
      var n = ' ${normalizar(parte)}';
      for (final regla in _versionesEnAnexo.values) {
        n = n.replaceAll(regla, ' ');
      }
      n = n.replaceAll(RegExp(_adorno.pattern), ' ').trim();
      // Si no queda nada más que adornos o años, se descarta el trozo
      if (n.isEmpty || RegExp(r'^\d{4}$').hasMatch(n)) continue;
    }
    if (parte.trim().isNotEmpty) partes.add(parte.trim());
  }

  var artistas = artistasDe(artista);
  var nombreArtista = artistaDesconocido(artista)
      ? ''
      : limpiarArtista(artista);
  var deducido = false;
  if (partes.length >= 2) {
    if (artistas.isEmpty) {
      // Sin artista: se supone "Artista - Canción"
      artistas = artistasDe(partes.first);
      nombreArtista = partes.first;
      partes.removeAt(0);
      deducido = true;
    } else {
      // Se quita el trozo que repite al artista (en cualquier orden)
      final sinArtista = partes
          .where((p) => !artistas.contains(_pegado(p)))
          .toList();
      if (sinArtista.isNotEmpty) {
        partes
          ..clear()
          ..addAll(sinArtista);
      }
    }
  }

  var limpio = normalizar(tituloBase(partes.join(' ')));
  for (final (nombre, regla) in _versionAlFinal.entries.map(
    (e) => (e.key, e.value),
  )) {
    final sin = limpio.replaceFirst(regla, '');
    if (sin != limpio && sin.isNotEmpty) {
      versiones.add(nombre);
      limpio = sin;
    }
  }
  var antes = '';
  while (antes != limpio) {
    antes = limpio;
    limpio = limpio.replaceFirst(_adornoAlFinal, '');
  }

  return Huella(
    titulo: limpio,
    artistas: artistas,
    versiones: versiones,
    numeros: RegExp(r'\b(\d+|ii|iii|iv)\b')
        .allMatches(limpio)
        .map((m) => m[0]!)
        .toSet(),
    duracion: duracion,
    tamano: tamano,
    deducido: deducido,
    palabrasArtista: normalizar(nombreArtista)
        .split(' ')
        .where((p) => p.isNotEmpty)
        .toSet(),
  );
}

// Cuántas palabras comparten (0 a 1)
double _dice(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  return 2 * a.intersection(b).length / (a.length + b.length);
}

// Parecido letra por letra (0 a 1), para errores de escritura
double _porLetras(String a, String b) {
  final corto = a.length < b.length ? a.length : b.length;
  final largo = a.length > b.length ? a.length : b.length;
  // En textos cortos una letra cambia la canción ("Stay" / "Slay")
  if (corto < 8 || corto / largo < 0.7) return 0;
  var anterior = List<int>.generate(b.length + 1, (i) => i);
  var actual = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    actual[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cambio = anterior[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      final borrar = anterior[j] + 1;
      final poner = actual[j - 1] + 1;
      var menor = cambio < borrar ? cambio : borrar;
      if (poner < menor) menor = poner;
      actual[j] = menor;
    }
    final paso = anterior;
    anterior = actual;
    actual = paso;
  }
  return 1 - anterior[b.length] / largo;
}

double _parecidoTitulos(Huella a, Huella b) {
  if (a.titulo.isEmpty || b.titulo.isEmpty) return 0;
  if (a.titulo.replaceAll(' ', '') == b.titulo.replaceAll(' ', '')) return 1;
  final palabras = _dice(a.palabras, b.palabras);
  final letras = _porLetras(a.titulo, b.titulo);
  return palabras > letras ? palabras : letras;
}

bool _mismoArtista(Set<String> a, Set<String> b) => a.any(
  (x) => b.any(
    (y) =>
        x == y ||
        (x.length >= 5 && y.length >= 5 && (x.contains(y) || y.contains(x))),
  ),
);

// Porcentaje (0 a 100) de que sean la misma canción
int coincidencia(Huella a, Huella b) {
  final distancia = (a.duracion > 0 && b.duracion > 0)
      ? (a.duracion - b.duracion).abs()
      : null;
  // El mismo archivo, aunque se llame de otra forma
  if (a.tamano > 0 && a.tamano == b.tamano && distancia == 0) return 100;

  if (a.versiones.length != b.versiones.length ||
      !a.versiones.containsAll(b.versiones)) {
    return 0;
  }

  var t = _parecidoTitulos(a, b);
  final conArtistas = a.artistas.isNotEmpty && b.artistas.isNotEmpty;
  if (conArtistas && !_mismoArtista(a.artistas, b.artistas)) {
    // "Canción - Artista" contra "Artista - Canción"
    final juntas = _dice(a.todasLasPalabras, b.todasLasPalabras);
    if (!(a.deducido || b.deducido) || juntas < 0.8) {
      return (t * 50).round(); // mismo título, distinto artista
    }
    t = juntas;
  } else if (a.deducido != b.deducido || !conArtistas) {
    final juntas = _dice(a.todasLasPalabras, b.todasLasPalabras);
    if (juntas > t && juntas >= 0.8) t = juntas;
  }

  var puntos = (t * 100).round();
  if (a.numeros.length != b.numeros.length ||
      !a.numeros.containsAll(b.numeros)) {
    return puntos > 60 ? 60 : puntos;
  }
  if (!conArtistas) puntos -= 3;
  if (distancia != null) {
    if (distancia <= 2) {
      if (t >= 0.75) puntos += 5;
    } else if (distancia > 45) {
      puntos -= conArtistas ? 25 : 35;
    } else if (distancia > 15) {
      puntos -= 20;
    } else if (distancia > 5) {
      puntos -= 8;
    }
  }
  return puntos.clamp(0, 100);
}

// Lo que se escribe en Descargar contra las canciones que ya tienes.
// La consulta se prepara una vez y sirve para compararla con todas
int Function(Huella cancion) comparadorTexto(String consulta) {
  final partes = separarArtistaCancion(consulta);
  if (partes != null) {
    final normal = huella(titulo: partes.cancion, artista: partes.artista);
    final alReves = huella(titulo: partes.artista, artista: partes.cancion);
    return (cancion) {
      final a = coincidencia(normal, cancion);
      final b = coincidencia(alReves, cancion);
      return a > b ? a : b;
    };
  }
  final q = huella(titulo: consulta, artista: '');
  return (cancion) {
    if (q.versiones.length != cancion.versiones.length ||
        !q.versiones.containsAll(cancion.versiones)) {
      return 0;
    }
    final solo = _parecidoTitulos(q, cancion);
    // "artista canción" sin guion: cuenta solo si nombra parte del título
    final conArtista = q.palabras.intersection(cancion.palabras).isEmpty
        ? 0.0
        : _dice(q.palabras, {
            ...cancion.palabras,
            for (final p in q.palabras)
              if (cancion.artistas.any((a) => a.contains(p))) p,
          });
    return ((solo > conArtista ? solo : conArtista) * 100).round();
  };
}

int coincidenciaTexto(String consulta, Huella cancion) =>
    comparadorTexto(consulta)(cancion);

// Todas las parejas que superan el umbral: (i, j, porcentaje), de más a menos
List<(int, int, int)> buscarPares(List<Huella> huellas) {
  // Solo se comparan las que comparten alguna palabra o pesan lo mismo
  final grupos = <String, List<int>>{};
  for (var i = 0; i < huellas.length; i++) {
    final h = huellas[i];
    for (final clave in {
      ...h.palabras,
      h.titulo.replaceAll(' ', ''),
      if (h.tamano > 0) '#${h.tamano}',
    }) {
      grupos.putIfAbsent(clave, () => []).add(i);
    }
  }
  final vistos = <int>{};
  final pares = <(int, int, int)>[];
  for (final grupo in grupos.values) {
    for (var x = 0; x < grupo.length; x++) {
      for (var y = x + 1; y < grupo.length; y++) {
        final i = grupo[x], j = grupo[y];
        if (i == j || !vistos.add(i * huellas.length + j)) continue;
        final p = coincidencia(huellas[i], huellas[j]);
        if (p >= umbralRepetida) pares.add((i, j, p));
      }
    }
  }
  pares.sort((a, b) => b.$3.compareTo(a.$3));
  return pares;
}
