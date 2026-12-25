import 'busqueda.dart' show normalizar;

// =============================================================
//  ORDEN DE LAS LISTAS (solo Dart, sin Flutter)
//  El botón de orden va rotando entre estos criterios.
//  "Personalizado" es el orden que el usuario arma a mano
//  arrastrando; los demás solo cambian cómo se MUESTRA la lista
//  y nunca borran el orden personalizado guardado.
// =============================================================

enum Orden { personalizado, lista, titulo, artista, album, recientes, antiguas }

extension EtiquetaOrden on Orden {
  String get etiqueta => switch (this) {
        Orden.personalizado => 'Personalizado',
        Orden.lista => 'Por lista',
        Orden.titulo => 'Por título',
        Orden.artista => 'Por artista',
        Orden.album => 'Por álbum',
        Orden.recientes => 'Recientes',
        Orden.antiguas => 'Antiguas',
      };
}

// Criterios que ofrece cada tipo de lista (en el orden en que rotan)
const ordenesPlaylist = [
  Orden.personalizado,
  Orden.titulo,
  Orden.artista,
  Orden.album,
  Orden.recientes,
  Orden.antiguas,
];
const ordenesCanciones = [
  Orden.titulo,
  Orden.artista,
  Orden.album,
  Orden.recientes,
  Orden.antiguas,
];
// Para las playlists dentro del Menú: "Por lista" = por nombre de la lista
const ordenesDelMenu = [
  Orden.personalizado,
  Orden.lista,
  Orden.recientes,
  Orden.antiguas,
];

// El siguiente criterio al tocar el botón. Si el actual no está en la
// lista (por ejemplo, uno guardado de otra versión) empieza por el primero.
Orden siguienteOrden(Orden actual, List<Orden> disponibles) {
  final i = disponibles.indexOf(actual);
  return disponibles[(i + 1) % disponibles.length];
}

Orden? ordenDeNombre(String? nombre) {
  for (final o in Orden.values) {
    if (o.name == nombre) return o;
  }
  return null;
}

// Compara textos como lo haría una persona: sin tildes ni mayúsculas y con
// los números por su valor ("Canción 2" va antes que "Canción 10").
int compararNatural(String a, String b) {
  final ta = _trozos(normalizar(a));
  final tb = _trozos(normalizar(b));
  final n = ta.length < tb.length ? ta.length : tb.length;
  for (var i = 0; i < n; i++) {
    final x = ta[i];
    final y = tb[i];
    final xNum = _esNumero(x);
    final yNum = _esNumero(y);
    int c;
    if (xNum && yNum) {
      final xs = x.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      final ys = y.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      c = xs.length != ys.length ? xs.length.compareTo(ys.length) : xs.compareTo(ys);
    } else if (xNum != yNum) {
      c = xNum ? -1 : 1; // los números van antes que las letras
    } else {
      c = x.compareTo(y);
    }
    if (c != 0) return c;
  }
  return ta.length.compareTo(tb.length);
}

List<String> _trozos(String texto) =>
    RegExp(r'\d+|\D+').allMatches(texto).map((m) => m[0]!).toList();

bool _esNumero(String trozo) => trozo.codeUnitAt(0) >= 48 && trozo.codeUnitAt(0) <= 57;

// Devuelve una copia ordenada (no toca la lista original).
//  - personalizado: tal cual está guardada la lista
//  - lista / titulo: por el texto de [titulo] (el nombre de la lista o de la canción)
//  - artista: por artista y luego por título
//  - album: por álbum (los que no tienen, al final) y luego por título
//  - recientes / antiguas: por [fecha] (milisegundos)
// Cuando dos elementos empatan se conserva el orden que tenían.
List<T> ordenar<T>(
  List<T> elementos,
  Orden orden, {
  required String Function(T) titulo,
  String Function(T)? artista,
  String Function(T)? album,
  required int Function(T) fecha,
}) {
  if (orden == Orden.personalizado) return List<T>.of(elementos);
  final indices = List<int>.generate(elementos.length, (i) => i);

  int porTitulo(int i, int j) =>
      compararNatural(titulo(elementos[i]), titulo(elementos[j]));

  int comparar(int i, int j) {
    final a = elementos[i];
    final b = elementos[j];
    switch (orden) {
      case Orden.personalizado:
        return 0;
      case Orden.lista:
      case Orden.titulo:
        return porTitulo(i, j);
      case Orden.artista:
        final ar = compararNatural(artista?.call(a) ?? '', artista?.call(b) ?? '');
        return ar != 0 ? ar : porTitulo(i, j);
      case Orden.album:
        final x = album?.call(a) ?? '';
        final y = album?.call(b) ?? '';
        if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
        final al = compararNatural(x, y);
        return al != 0 ? al : porTitulo(i, j);
      case Orden.recientes:
        return fecha(b).compareTo(fecha(a));
      case Orden.antiguas:
        return fecha(a).compareTo(fecha(b));
    }
  }

  indices.sort((i, j) {
    final c = comparar(i, j);
    return c != 0 ? c : i.compareTo(j);
  });
  return [for (final i in indices) elementos[i]];
}

// 1797201375185 -> "13/12/2026"
String fechaCorta(int milisegundos) {
  if (milisegundos <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(milisegundos);
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(d.day)}/${dos(d.month)}/${dos(d.year % 100)}';
}
