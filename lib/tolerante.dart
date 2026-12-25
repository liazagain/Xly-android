// =============================================================
//  BÚSQUEDA QUE PERDONA ERRORES (solo Dart, sin Flutter)
//  "ur" = "you're", letras repetidas y errores de tecleo
// =============================================================
import 'busqueda.dart';

// Formas de escribir lo mismo. Se aplica a lo escrito Y a lo buscado
const _equivalentes = <String, String>{
  'u': 'you',
  'ya': 'you',
  'ur': 'youre',
  'your': 'youre',
  'r': 'are',
  'im': 'i am',
  'gonna': 'going to',
  'wanna': 'want to',
  'gotta': 'got to',
  'cuz': 'because',
  'coz': 'because',
  'cause': 'because',
  'luv': 'love',
  'pls': 'please',
  'plz': 'please',
  'thx': 'thanks',
  'q': 'que',
  'k': 'que',
  'xq': 'porque',
  'pq': 'porque',
  'porq': 'porque',
  'tmb': 'tambien',
  'tbm': 'tambien',
  'pa': 'para',
};

final _apostrofos = RegExp("['’‘`´]");
final _repetidas = RegExp(r'(\p{L})\1{2,}', unicode: true);

// El texto en palabras ya igualadas: "Uuur  SOOO" -> [youre, so]
List<String> palabrasTolerantes(String texto) {
  final limpio = normalizar(texto.replaceAll(_apostrofos, ''));
  final palabras = <String>[];
  for (var p in limpio.split(' ')) {
    if (p.isEmpty) continue;
    p = p.replaceAllMapped(_repetidas, (m) => m[1]!);
    palabras.addAll((_equivalentes[p] ?? p).split(' '));
  }
  return palabras;
}

// Iguales, o con un error de tecleo (dos si la palabra es larga).
// Las de menos de 4 letras tienen que ser exactas
bool parecidas(String a, String b) {
  if (a == b) return true;
  final corta = a.length < b.length ? a.length : b.length;
  if (corta < 3 || (a.length < 4 && b.length < 4)) return false;
  final permitidos = corta >= 8 ? 2 : 1;
  if ((a.length - b.length).abs() > permitidos) return false;
  return _distancia(a, b) <= permitidos;
}

// Cambios para pasar de una a otra (dos letras cruzadas cuentan como uno)
int _distancia(String a, String b) {
  var dosAtras = List<int>.filled(b.length + 1, 0);
  var anterior = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final fila = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final igual = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = anterior[j - 1] + igual;
      if (anterior[j] + 1 < v) v = anterior[j] + 1;
      if (fila[j - 1] + 1 < v) v = fila[j - 1] + 1;
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          dosAtras[j - 2] + 1 < v) {
        v = dosAtras[j - 2] + 1;
      }
      fila[j] = v;
    }
    dosAtras = anterior;
    anterior = fila;
  }
  return anterior[b.length];
}

// Buscador normal: cada palabra escrita está en el texto, en cualquier orden
bool tienePalabras(List<String> texto, List<String> buscadas) =>
    buscadas.isNotEmpty &&
    buscadas.every(
      (b) => texto.any((t) => t.contains(b) || parecidas(t, b)),
    );

// Frase de una letra: las palabras seguidas (la última puede ir a medias)
bool tieneFrase(List<String> texto, List<String> frase) {
  if (frase.isEmpty) return false;
  for (var i = 0; i + frase.length <= texto.length; i++) {
    var j = 0;
    while (j < frase.length &&
        (parecidas(texto[i + j], frase[j]) ||
            (j == frase.length - 1 && texto[i + j].startsWith(frase[j])))) {
      j++;
    }
    if (j == frase.length) return true;
  }
  return false;
}
