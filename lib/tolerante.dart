// =============================================================
//  PREDICCIÓN DE BÚSQUEDA (solo Dart, sin Flutter)
//  No decide "sí o no": da una nota de 0 a 1. Perdona errores,
//  abreviaturas, palabras pegadas o partidas, iniciales y
//  escribir "como suena".
// =============================================================
import 'dart:math';

import 'busqueda.dart';

const notaSegura = 0.72; // coincide
const notaParecida = 0.4; // "quizás buscabas"

// Palabras que significan lo mismo
const _grupos = <List<String>>[
  ['you', 'u', 'ya', 'yu'],
  ['are', 'r'],
  ['youre', 'ur', 'your'],
  ['why', 'y'],
  ['to', 'too', '2', 'two'],
  ['for', '4', 'four'],
  ['because', 'cuz', 'coz', 'cause', 'bc', 'cos'],
  ['love', 'luv'],
  ['please', 'pls', 'plz'],
  ['thanks', 'thx'],
  ['night', 'nite'],
  ['tonight', 'tonite', '2nite'],
  ['light', 'lite'],
  ['que', 'q', 'k', 'ke'],
  ['porque', 'xq', 'pq', 'porq', 'xk'],
  ['tambien', 'tmb', 'tbm'],
  ['para', 'pa'],
  ['and', 'n'],
];

// Atajos de varias palabras (se abren en lo escrito y en lo buscado)
const _frases = <String, String>{
  'im': 'i am',
  'gonna': 'going to',
  'wanna': 'want to',
  'gotta': 'got to',
  'idk': 'i dont know',
  'tqm': 'te quiero mucho',
  'tkm': 'te quiero mucho',
};

final Map<String, Set<String>> _variantes = () {
  final m = <String, Set<String>>{};
  for (final g in _grupos) {
    for (final p in g) {
      m.putIfAbsent(p, () => {p}).addAll(g);
    }
  }
  return m;
}();

// Pesan menos: acertar solo estas no dice mucho
const _comunes = {
  'a', 'an', 'the', 'i', 'am', 'you', 'u', 'are', 'r', 'is', 'to', 'of', 'in',
  'on', 'me', 'my', 'it', 'el', 'la', 'los', 'las', 'un', 'una', 'de', 'del',
  'y', 'en', 'mi', 'tu', 'te', 'lo', 'que', 'q',
};

final _apostrofos = RegExp("['’‘`´]");
final _repetidas = RegExp(r'(\p{L})\1{2,}', unicode: true);

// El texto en palabras ya igualadas: "Uuur  SOOO" -> [ur, so]
List<String> palabrasTolerantes(String texto) {
  final limpio = normalizar(texto.replaceAll(_apostrofos, ''));
  return [
    for (var p in limpio.split(' '))
      if (p.isNotEmpty)
        ...(_frases[p = p.replaceAllMapped(_repetidas, (m) => m[1]!)] ?? p)
            .split(' '),
  ];
}

// Lo escrito con las abreviaturas completas ("r u" -> "are you").
// null si no cambia nada
String? textoCorregido(String texto) {
  const completas = {
    'u': 'you', 'ya': 'you', 'yu': 'you', 'r': 'are', 'ur': 'youre',
    'luv': 'love', 'pls': 'please', 'plz': 'please', 'thx': 'thanks',
    'nite': 'night', 'tonite': 'tonight', 'cuz': 'because', 'coz': 'because',
    'q': 'que', 'xq': 'porque', 'pq': 'porque', 'tmb': 'tambien',
  };
  final antes = palabrasTolerantes(texto);
  final despues = [for (final p in antes) completas[p] ?? p].join(' ');
  return despues == normalizar(texto) ? null : despues;
}

// Cómo "suena" una palabra (inglés y español)
String sonido(String p) => p
    .replaceAll('ph', 'f')
    .replaceAll('qu', 'k')
    .replaceAll('ck', 'k')
    .replaceAll(RegExp(r'c(?=[eiy])'), 's')
    .replaceAll('c', 'k')
    .replaceAll('z', 's')
    .replaceAll('v', 'b')
    .replaceAll('ll', 'y')
    .replaceAll(RegExp(r'^h'), '')
    .replaceAll(RegExp(r'(?<=...)e$'), '')
    .replaceAllMapped(RegExp(r'(.)\1'), (m) => m[1]!);

const _teclado = ['qwertyuiop', 'asdfghjklñ', 'zxcvbnm'];

bool _vecinas(String a, String b) {
  for (var f = 0; f < 3; f++) {
    final c = _teclado[f].indexOf(a);
    if (c < 0) continue;
    for (var g = max(0, f - 1); g <= min(2, f + 1); g++) {
      final d = _teclado[g].indexOf(b);
      if (d >= 0 && (c - d).abs() <= 1) return true;
    }
  }
  return false;
}

// Costo de pasar de una a otra: un dedo que se va a la tecla de al lado,
// una vocal cambiada o dos letras cruzadas cuestan menos
double _costo(String a, String b) {
  var dosAtras = List<double>.filled(b.length + 1, 0);
  var anterior = List<double>.generate(b.length + 1, (j) => j.toDouble());
  for (var i = 1; i <= a.length; i++) {
    final fila = List<double>.filled(b.length + 1, 0)..[0] = i.toDouble();
    for (var j = 1; j <= b.length; j++) {
      final x = a[i - 1], y = b[j - 1];
      final cambio = x == y
          ? 0.0
          : _vecinas(x, y)
          ? 0.7
          : 'aeiou'.contains(x) && 'aeiou'.contains(y)
          ? 0.8
          : 1.0;
      var v = min(anterior[j - 1] + cambio, min(anterior[j], fila[j - 1]) + 1);
      if (i > 1 && j > 1 && x == b[j - 2] && a[i - 2] == y) {
        v = min(v, dosAtras[j - 2] + 0.8);
      }
      fila[j] = v;
    }
    dosAtras = anterior;
    anterior = fila;
  }
  return anterior[b.length];
}

// Qué tanto puede ser [t] (lo que hay) lo que quiso decir [q] (lo escrito)
double _semejanza(String q, String t) {
  if (q == t) return 1;
  if (t.startsWith(q)) return q.length >= 2 ? 0.9 : 0.75;
  if (q.length >= 3 && t.contains(q)) return 0.75;
  if (q.length < 2 || t.length < 2) return 0;
  if (sonido(q) == sonido(t)) return 0.85;
  final largo = max(q.length, t.length);
  if (largo == 2) return q[0] == t[0] && _vecinas(q[1], t[1]) ? 0.4 : 0;
  final permitido = largo >= 8 ? 2.6 : (largo >= 5 ? 2.0 : 1.0);
  if ((q.length - t.length).abs() <= permitido) {
    final c = _costo(q, t);
    if (c <= permitido) {
      if (largo <= 3) return c < 1 ? 0.65 : 0.55;
      return max(0.45, 0.85 - c / largo);
    }
  }
  // Palabra a medio escribir y además con un error
  if (q.length >= 4 && t.length > q.length) {
    if (_costo(q, t.substring(0, q.length)) <= 1) return 0.6;
  }
  return 0;
}

// Una búsqueda ya preparada. Recuerda las comparaciones para ir rápido
class Consulta {
  Consulta(String texto) : palabras = palabrasTolerantes(texto);

  // La misma búsqueda se reutiliza: no se recalcula en cada canción
  static final Map<String, Consulta> _recientes = {};
  static Consulta de(String texto) {
    if (_recientes.length > 8) _recientes.clear();
    return _recientes.putIfAbsent(texto, () => Consulta(texto));
  }

  final List<String> palabras;
  final Map<String, Map<String, double>> _hechas = {};

  double parecido(String q, String t) =>
      (_hechas[q] ??= {})[t] ??= _comparar(q, t);

  double _comparar(String q, String t) {
    var mejor = _semejanza(q, t);
    for (final v in _variantes[q] ?? const <String>{}) {
      if (mejor >= 1) break;
      if (v == t) mejor = max(mejor, 0.97);
    }
    return mejor;
  }

  static double peso(String p) => _comunes.contains(p) ? 0.6 : 1;

  double _mejorEn(String q, Iterable<String> texto) {
    var mejor = 0.0;
    for (final t in texto) {
      mejor = max(mejor, parecido(q, t));
      if (mejor >= 1) break;
    }
    return mejor;
  }

  // "rusad" -> r + u + sad
  double _pegadas(String q, Set<String> texto) {
    double? partir(String resto, int trozos) {
      if (resto.isEmpty) return 0;
      var mejor = trozos > 0 ? _mejorEn(resto, texto) : 0.0;
      double? nota = mejor >= 0.55 ? mejor * resto.length : null;
      if (trozos >= 4) return nota;
      for (var n = 1; n < resto.length; n++) {
        final a = resto.substring(0, n);
        if (!texto.contains(a) && !_variantes.containsKey(a)) continue;
        final v = _mejorEn(a, texto);
        if (v < 0.9) continue;
        final sigue = partir(resto.substring(n), trozos + 1);
        if (sigue != null) nota = max(nota ?? 0, v * n + sigue);
      }
      return nota;
    }

    return (partir(q, 0) ?? 0) / q.length;
  }

  // Nota de 0 a 1 de un texto (título, artista, álbum...)
  double nota(List<String> texto) {
    if (palabras.isEmpty || texto.isEmpty) return 0;
    final unicas = texto.toSet();
    final notas = [for (final q in palabras) _mejorEn(q, unicas)];
    for (var i = 0; i < palabras.length; i++) {
      // "some one" -> "someone"
      if (i + 1 < palabras.length &&
          unicas.contains(palabras[i] + palabras[i + 1])) {
        notas[i] = notas[i + 1] = 1;
      }
      if (notas[i] < 0.6 && palabras[i].length >= 4) {
        notas[i] = max(notas[i], _pegadas(palabras[i], unicas) * 0.95);
      }
    }
    var suma = 0.0, total = 0.0;
    for (var i = 0; i < palabras.length; i++) {
      suma += notas[i] * peso(palabras[i]);
      total += peso(palabras[i]);
    }
    return suma / total;
  }

  // Iniciales: "aym" -> Are You Mad
  double iniciales(List<String> titulo) {
    if (palabras.length != 1 || palabras.first.length < 3) return 0;
    final siglas = titulo.map((p) => p.substring(0, 1)).join();
    return siglas.startsWith(palabras.first) ? 0.75 : 0;
  }

  // La frase dentro de una letra: admite palabras cambiadas, saltadas o de
  // más. Devuelve la nota y dónde empieza y termina el mejor trozo
  ({double nota, int desde, int hasta}) enLetra(List<String> letra) {
    const nada = (nota: 0.0, desde: 0, hasta: 0);
    if (palabras.isEmpty || letra.isEmpty) return nada;
    final total = palabras.fold(0.0, (s, p) => s + peso(p));
    // Si ni sueltas aparecen, no hace falta mirar el orden
    final unicas = letra.toSet();
    var tope = 0.0;
    for (final q in palabras) {
      tope += _mejorEn(q, unicas) * peso(q);
    }
    if (tope / total < notaParecida) return nada;

    // Cada palabra escrita contra cada palabra de la letra, una sola vez
    final n = palabras.length;
    final valores = [
      for (final q in palabras)
        () {
          final de = _hechas[q] ??= {};
          return [for (final t in letra) de[t] ??= _comparar(q, t)];
        }(),
    ];
    final pesos = [for (final q in palabras) peso(q)];
    var mejor = nada;
    final fila = List<double>.filled(n + 3, 0);
    for (var i = 0; i < letra.length; i++) {
      if (valores[0][i] == 0 && (n < 2 || valores[1][i] == 0)) continue;
      final ancho = min(letra.length - i, n + 2);
      // Mejor forma de emparejar las palabras respetando el orden
      fila.fillRange(0, fila.length, 0);
      for (var k = 0; k < n; k++) {
        var diagonal = fila[0];
        for (var j = 1; j <= ancho; j++) {
          final arriba = fila[j];
          var v = diagonal + valores[k][i + j - 1] * pesos[k];
          if (arriba > v) v = arriba;
          if (fila[j - 1] > v) v = fila[j - 1];
          fila[j] = v;
          diagonal = arriba;
        }
      }
      final nota = fila[ancho] / total;
      if (nota > mejor.nota) {
        mejor = (nota: nota, desde: i, hasta: i + ancho - 1);
        if (nota >= 0.999) break;
      }
    }
    return mejor;
  }
}
