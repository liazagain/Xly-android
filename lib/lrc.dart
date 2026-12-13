// =============================================================
//  LETRAS (formato .lrc): leer, escribir y sincronizar
//  Aquí no hay nada de pantalla: solo la "lógica", para que las
//  pantallas (pantalla_letra.dart) se ocupen solo de dibujar.
// =============================================================

class LineaLetra {
  const LineaLetra(this.tiempo, this.texto);

  final Duration tiempo; // cuándo empieza esta línea
  final String texto;
}

// Convierte el texto de un .lrc en una lista de líneas con tiempo.
// Ejemplo de línea:  [01:23.45] I don't wanna hate you
List<LineaLetra> parsearLrc(String texto) {
  final marca = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  final marcaPalabra = RegExp(r'<\d+:\d+(?:[.:]\d+)?>'); // LRC "enhanced"
  final lineas = <LineaLetra>[];

  for (final linea in texto.split(RegExp(r'\r?\n'))) {
    final marcas = marca.allMatches(linea).toList();
    if (marcas.isEmpty) continue; // metadatos como [ar:...] se ignoran
    final letra =
        linea.replaceAll(marca, '').replaceAll(marcaPalabra, '').trim();
    for (final m in marcas) {
      final minutos = int.parse(m.group(1)!);
      final segundos = int.parse(m.group(2)!);
      final fraccion = m.group(3);
      var ms = 0;
      if (fraccion != null) {
        ms = int.parse(fraccion.padRight(3, '0').substring(0, 3));
      }
      lineas.add(LineaLetra(
        Duration(minutes: minutos, seconds: segundos, milliseconds: ms),
        letra,
      ));
    }
  }
  lineas.sort((a, b) => a.tiempo.compareTo(b.tiempo));
  return lineas;
}

// Una línea que se puede modificar (para editar y sincronizar)
class LineaEditable {
  LineaEditable(this.tiempo, this.texto);

  Duration? tiempo; // null = todavía sin sincronizar
  String texto;
}

// Lee una letra con tiempos (.lrc) o una letra normal, línea por línea
List<LineaEditable> leerLineas(String contenido) {
  final conTiempo = parsearLrc(contenido);
  if (conTiempo.isNotEmpty) {
    return [for (final l in conTiempo) LineaEditable(l.tiempo, l.texto)];
  }
  final dato = RegExp(r'^\[[a-z]+:.*\]$', caseSensitive: false); // [ar:...]
  return [
    for (final linea in contenido.split(RegExp(r'\r?\n')))
      if (linea.trim().isNotEmpty && !dato.hasMatch(linea.trim()))
        LineaEditable(null, linea.trim()),
  ];
}

// Arma el contenido del archivo. Si alguna línea no tiene tiempo, se
// guarda como texto normal (se podrá sincronizar después).
String escribirLetra(List<LineaEditable> lineas) {
  if (lineas.any((l) => l.tiempo == null)) {
    return lineas.map((l) => l.texto).join('\n');
  }
  String dos(int n) => n.toString().padLeft(2, '0');
  var anterior = Duration.zero;
  final salida = <String>[];
  for (final l in lineas) {
    // Los tiempos nunca retroceden: así las líneas no cambian de orden
    final t = l.tiempo! < anterior ? anterior : l.tiempo!;
    anterior = t;
    salida.add('[${dos(t.inMinutes)}:${dos(t.inSeconds % 60)}.'
        '${dos(t.inMilliseconds % 1000 ~/ 10)}]${l.texto}');
  }
  return salida.join('\n');
}

// 62100 ms -> "1:02.1"   (null -> "--:--")
String marcaDeTiempo(Duration? t) {
  if (t == null) return '--:--';
  final segundos = (t.inSeconds % 60).toString().padLeft(2, '0');
  return '${t.inMinutes}:$segundos.${t.inMilliseconds % 1000 ~/ 100}';
}

// Tiempo para una línea nueva puesta debajo de la línea [i]
Duration? tiempoParaLineaNueva(List<LineaEditable> lineas, int i) {
  final antes = lineas[i].tiempo;
  if (antes == null) return null;
  final despues = i + 1 < lineas.length ? lineas[i + 1].tiempo : null;
  if (despues == null) return antes + const Duration(seconds: 2);
  return antes + (despues - antes) ~/ 2;
}

// El "marcador" de la pantalla Sincronizar: recuerda en qué línea vas y
// lo que había antes de cada marca, para poder deshacer.
class Sincronizador {
  Sincronizador(this.lineas);

  final List<LineaEditable> lineas;
  int indice = 0; // la línea que se marca al tocar MARCAR
  final List<({int indice, Duration? antes})> _historial = [];

  bool get hayCambios => _historial.isNotEmpty;
  bool get terminado => indice >= lineas.length;
  int get sinTiempo => lineas.where((l) => l.tiempo == null).length;
  int get marcadas => _historial.map((m) => m.indice).toSet().length;

  void marcar(Duration momento) {
    if (terminado) return;
    _historial.add((indice: indice, antes: lineas[indice].tiempo));
    lineas[indice].tiempo = momento;
    indice++;
  }

  void deshacer() {
    if (_historial.isEmpty) return;
    final ultima = _historial.removeLast();
    lineas[ultima.indice].tiempo = ultima.antes;
    indice = ultima.indice;
  }
}
