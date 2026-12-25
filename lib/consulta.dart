// =============================================================
//  BÚSQUEDA CON SÍMBOLOS (solo Dart, sin Flutter)
//    !nombre   quita ese artista, álbum, canción o playlist
//    #filtro   solo las que cumplen (#favoritas, #sinletra...)
//    $frase    canciones cuya letra tenga esa frase
//  Todo se puede combinar. Lo que se toca en las sugerencias queda
//  como "ficha"; lo que se está escribiendo es la ficha "pendiente".
// =============================================================

import 'busqueda.dart';
import 'tolerante.dart';

enum TipoFicha { excluir, filtro, letra }

class Ficha {
  const Ficha(this.tipo, this.valor);

  final TipoFicha tipo;
  final String valor;

  String get etiqueta => switch (tipo) {
    TipoFicha.excluir => 'sin $valor',
    TipoFicha.filtro => '#$valor',
    TipoFicha.letra => 'letra: $valor',
  };

  @override
  bool operator ==(Object other) =>
      other is Ficha && other.tipo == tipo && other.valor == valor;

  @override
  int get hashCode => Object.hash(tipo, valor);
}

const filtrosDisponibles = <String, String>{
  'favoritas': 'Las que tienen corazón',
  'sinletra': 'Las que no tienen letra',
  'sinportada': 'Las que no tienen portada',
  'nuevas': 'Añadidas en los últimos 7 días',
  'sinescuchar': 'Las que nunca has reproducido',
};

// Lo que la búsqueda necesita saber de una canción
class Buscable {
  Buscable({
    required this.titulo,
    required this.artista,
    this.album = '',
    this.extra = '',
    this.listas = const [],
    this.favorita = false,
    this.conLetra = false,
    this.conPortada = false,
    this.nueva = false,
    this.escuchada = false,
    String Function()? letra,
  }) : _leerLetra = letra;

  final String titulo;
  final String artista;
  final String album;
  final String extra; // nombre del archivo, por ejemplo
  final List<String> listas; // nombres de las playlists donde está
  final bool favorita;
  final bool conLetra;
  final bool conPortada;
  final bool nueva;
  final bool escuchada;
  final String Function()? _leerLetra;

  late final String texto = normalizar('$titulo $artista $album $extra');

  // La letra en una sola tira: así una frase que sigue en la línea de abajo
  // también se encuentra
  late final String letra = normalizar(
    (_leerLetra?.call() ?? '').replaceAll(
      RegExp(r'\[[^\]\n]*\]|<[^>\n]*>'),
      ' ',
    ),
  );

  late final List<String> palabras =
      palabrasTolerantes('$titulo $artista $album $extra');
  late final List<String> palabrasLetra = palabrasTolerantes(
    (_leerLetra?.call() ?? '').replaceAll(
      RegExp(r'\[[^\]\n]*\]|<[^>\n]*>'),
      ' ',
    ),
  );

  // Frase dentro de la letra: exacta o con errores de escritura
  bool letraTiene(String frase) =>
      letra.contains(normalizar(frase)) ||
      tieneFrase(palabrasLetra, palabrasTolerantes(frase));

  // Nombres con los que se puede excluir, por tipo
  late final Map<String, List<String>> nombres = {
    'Artista': [
      if (artista != 'Artista desconocido') ...{
        artista,
        artistaPrincipal(artista),
      },
    ],
    'Álbum': [if (album.isNotEmpty) album],
    'Playlist': listas,
    'Canción': {titulo, tituloBase(titulo)}.toList(),
  };

  late final Set<String> claves = {
    for (final lista in nombres.values)
      for (final n in lista) normalizar(n),
  }..remove('');
}

// Separa "love !Malcolm" en texto normal ("love") y lo que se está escribiendo
({String libre, Ficha? pendiente}) separarConsulta(String texto) {
  final marcas = RegExp(r'(^|\s)([!#$])').allMatches(texto).toList();
  if (marcas.isEmpty) return (libre: texto.trim(), pendiente: null);
  final m = marcas.last;
  final tipo = switch (m[2]) {
    '!' => TipoFicha.excluir,
    '#' => TipoFicha.filtro,
    _ => TipoFicha.letra,
  };
  // Lo que hay antes puede traer más símbolos: se separan también
  final antes = separarConsulta(texto.substring(0, m.start));
  return (
    libre: antes.libre,
    pendiente: Ficha(tipo, texto.substring(m.end).trim()),
  );
}

// Los símbolos escritos sin tocar la sugerencia ("!gym !Ana") también cuentan
({String libre, List<Ficha> fichas}) leerConsulta(
  String texto,
  Set<String> conocidos,
) {
  final trozos = texto.split(RegExp(r'(?=(?:^|\s)[!#$])'));
  final libre = <String>[];
  final fichas = <Ficha>[];
  for (final trozo in trozos) {
    final t = trozo.trim();
    if (t.isEmpty) continue;
    if (!'!#\$'.contains(t[0])) {
      libre.add(t);
      continue;
    }
    final valor = t.substring(1).trim();
    if (valor.isEmpty) continue;
    if (t[0] == r'$') {
      fichas.add(Ficha(TipoFicha.letra, valor));
      continue;
    }
    // "!Malcolm Todd love": se toma el nombre conocido más largo del principio
    final palabras = valor.split(RegExp(r'\s+'));
    var usadas = palabras.length;
    while (usadas > 0) {
      final nombre = palabras.take(usadas).join(' ');
      final sirve = t[0] == '!'
          ? conocidos.contains(normalizar(nombre))
          : filtrosDisponibles.containsKey(nombre.toLowerCase());
      if (sirve) {
        fichas.add(
          Ficha(
            t[0] == '!' ? TipoFicha.excluir : TipoFicha.filtro,
            t[0] == '!' ? nombre : nombre.toLowerCase(),
          ),
        );
        break;
      }
      usadas--;
    }
    // Lo que sobra es texto normal. Un símbolo a medio escribir no filtra nada
    if (usadas > 0) libre.addAll(palabras.skip(usadas));
  }
  return (libre: libre.join(' '), fichas: fichas);
}

bool _excluida(Buscable b, String valor, bool exacto) {
  final v = normalizar(valor);
  if (v.isEmpty) return false;
  return exacto ? b.claves.contains(v) : b.claves.any((c) => c.contains(v));
}

bool cumpleFicha(Buscable b, Ficha f, Set<String> conocidos) {
  switch (f.tipo) {
    case TipoFicha.excluir:
      // Si el nombre existe tal cual, solo ese; si no, todo lo que lo contenga
      return !_excluida(b, f.valor, conocidos.contains(normalizar(f.valor)));
    case TipoFicha.filtro:
      return switch (f.valor) {
        'favoritas' => b.favorita,
        'sinletra' => !b.conLetra,
        'sinportada' => !b.conPortada,
        'nuevas' => b.nueva,
        'sinescuchar' => !b.escuchada,
        _ => true,
      };
    case TipoFicha.letra:
      final frase = normalizar(f.valor);
      return frase.isEmpty || b.letraTiene(f.valor);
  }
}

// Todos los nombres que existen (para saber si "!x" es un nombre exacto)
Set<String> nombresConocidos(Iterable<Buscable> universo) => {
  for (final b in universo) ...b.claves,
};

List<T> filtrar<T>(
  List<T> items,
  Buscable Function(T) datos,
  String texto,
  List<Ficha> fichas,
  Set<String> conocidos,
) {
  final leido = leerConsulta(texto, conocidos);
  final libre = normalizar(leido.libre);
  final todas = [...fichas, ...leido.fichas];
  if (libre.isEmpty && todas.isEmpty) return items;
  return items.where((item) {
    final b = datos(item);
    return (b.texto.contains(libre) ||
            tienePalabras(b.palabras, palabrasTolerantes(leido.libre))) &&
        todas.every((f) => cumpleFicha(b, f, conocidos));
  }).toList();
}

// ---------- autocompletado ----------

class Sugerencia {
  const Sugerencia(this.ficha, this.titulo, this.detalle);

  final Ficha ficha;
  final String titulo;
  final String detalle;
}

String _cuantas(int n) => n == 1 ? '1 canción' : '$n canciones';

List<Sugerencia> sugerir(
  Ficha pendiente,
  List<Buscable> universo,
  Set<String> conocidos, {
  int maximo = 6,
}) {
  final v = normalizar(pendiente.valor);
  switch (pendiente.tipo) {
    case TipoFicha.filtro:
      return [
        for (final f in filtrosDisponibles.entries)
          if (f.key.startsWith(v.replaceAll(' ', '')))
            Sugerencia(
              Ficha(TipoFicha.filtro, f.key),
              '#${f.key}',
              '${f.value} · ${_cuantas(universo.where((b) => cumpleFicha(b, Ficha(TipoFicha.filtro, f.key), conocidos)).length)}',
            ),
      ];
    case TipoFicha.letra:
      if (v.length < 2) {
        return const [];
      }
      final n = universo.where((b) => b.letraTiene(pendiente.valor)).length;
      return [
        Sugerencia(
          Ficha(TipoFicha.letra, pendiente.valor),
          'Buscar "${pendiente.valor}" en las letras',
          _cuantas(n),
        ),
      ];
    case TipoFicha.excluir:
      // Un mismo nombre puede ser artista, álbum y canción: se juntan
      final encontrados =
          <String, ({String nombre, Set<String> tipos, Set<int> ids})>{};
      for (var i = 0; i < universo.length; i++) {
        universo[i].nombres.forEach((tipo, lista) {
          for (final nombre in lista) {
            final clave = normalizar(nombre);
            if (clave.isEmpty || (v.isNotEmpty && !clave.contains(v))) continue;
            if (v.isEmpty && tipo != 'Artista' && tipo != 'Playlist') continue;
            final e = encontrados.putIfAbsent(
              clave,
              () => (nombre: nombre, tipos: {}, ids: {}),
            );
            e.tipos.add(tipo);
            e.ids.add(i);
          }
        });
      }
      int rango(
        MapEntry<String, ({String nombre, Set<String> tipos, Set<int> ids})> e,
      ) {
        var r = e.key.startsWith(v)
            ? 0
            : ' ${e.key}'.contains(' $v')
            ? 2
            : 4;
        // Artistas y playlists primero
        if (!e.value.tipos.contains('Artista') &&
            !e.value.tipos.contains('Playlist')) {
          r++;
        }
        return r;
      }

      final orden = encontrados.entries.toList()
        ..sort((a, b) {
          final c = rango(a).compareTo(rango(b));
          if (c != 0) return c;
          final n = b.value.ids.length.compareTo(a.value.ids.length);
          return n != 0 ? n : a.key.compareTo(b.key);
        });
      return [
        for (final e in orden.take(maximo))
          Sugerencia(
            Ficha(TipoFicha.excluir, e.value.nombre),
            '!${e.value.nombre}',
            '${e.value.tipos.join(', ')} · quita ${_cuantas(universo.where((b) => b.claves.contains(e.key)).length)}',
          ),
      ];
  }
}
