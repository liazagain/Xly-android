// =============================================================
//  BÚSQUEDA CON SÍMBOLOS (solo Dart, sin Flutter)
//    !nombre   quita ese artista, álbum, canción o playlist
//    #filtro   solo las que cumplen (#favoritas, #sinletra...)
//    $frase    canciones cuya letra tenga esa frase
//  Todo se puede combinar. Lo que se toca en las sugerencias queda
//  como "ficha"; lo que se está escribiendo es la ficha "pendiente".
// =============================================================

import 'dart:math';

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

final _marcasLrc = RegExp(r'\[[^\]\n]*\]|<[^>\n]*>');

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
    this.gusto = 0,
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
  final double gusto; // 0 a 1: favorita y muy escuchada (desempata)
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
  late final List<String> palabrasTitulo = palabrasTolerantes(titulo);

  late final List<String> lineasLetra = [
    for (final l in (_leerLetra?.call() ?? '').split('\n'))
      if (l.replaceAll(_marcasLrc, ' ').trim().isNotEmpty)
        l.replaceAll(_marcasLrc, ' ').trim(),
  ];

  // Todas las palabras de la letra y en qué línea está cada una
  late final ({List<String> palabras, List<int> lineas}) letraPartida = () {
    final palabras = <String>[];
    final lineas = <int>[];
    for (var i = 0; i < lineasLetra.length; i++) {
      for (final p in palabrasTolerantes(lineasLetra[i])) {
        palabras.add(p);
        lineas.add(i);
      }
    }
    return (palabras: palabras, lineas: lineas);
  }();

  // Qué tanto está la frase en la letra, y el trozo donde está
  ({double nota, String fragmento}) enLetra(Consulta q) {
    final r = q.enLetra(letraPartida.palabras);
    if (r.nota < notaParecida) return (nota: r.nota, fragmento: '');
    final desde = letraPartida.lineas[r.desde];
    var hasta = desde;
    for (var i = r.desde; i <= r.hasta; i++) {
      if (q.palabras.any((p) => q.parecido(p, letraPartida.palabras[i]) > 0)) {
        hasta = letraPartida.lineas[i];
      }
    }
    return (
      nota: r.nota,
      fragmento: lineasLetra.sublist(desde, hasta + 1).join(' / '),
    );
  }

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
      return normalizar(f.valor).isEmpty ||
          b.letra.contains(normalizar(f.valor)) ||
          b.enLetra(Consulta.de(f.valor)).nota >= notaSegura;
  }
}

// Todos los nombres que existen (para saber si "!x" es un nombre exacto)
Set<String> nombresConocidos(Iterable<Buscable> universo) => {
  for (final b in universo) ...b.claves,
};

// Un resultado con su nota. [seguro] = coincide de verdad
class Hallazgo<T> {
  const Hallazgo(this.item, this.nota, {this.seguro = true, this.fragmento = ''});

  final T item;
  final double nota;
  final bool seguro;
  final String fragmento; // el trozo de la letra que coincidió
}

// "!" y "#" quitan de verdad. El texto y "$" puntúan y ordenan.
// [extra] suma puntos a lo que ya se eligió antes con esa búsqueda
List<Hallazgo<T>> buscar<T>(
  List<T> items,
  Buscable Function(T) datos,
  String texto,
  List<Ficha> fichas,
  Set<String> conocidos, {
  double Function(T)? extra,
}) {
  final leido = leerConsulta(texto, conocidos);
  final libre = normalizar(leido.libre);
  final todas = [...fichas, ...leido.fichas];
  final estrictas = todas.where((f) => f.tipo != TipoFicha.letra).toList();
  final frases = [
    for (final f in todas)
      if (f.tipo == TipoFicha.letra && normalizar(f.valor).isNotEmpty)
        (texto: normalizar(f.valor), consulta: Consulta.de(f.valor)),
  ];
  final consulta = Consulta(leido.libre);

  final candidatos = [
    for (final item in items)
      if (estrictas.every((f) => cumpleFicha(datos(item), f, conocidos))) item,
  ];
  if (libre.isEmpty && frases.isEmpty) {
    return [for (final item in candidatos) Hallazgo(item, 1)];
  }

  final puntuados = <({Hallazgo<T> h, double orden, int i})>[];
  for (var i = 0; i < candidatos.length; i++) {
    final item = candidatos[i];
    final b = datos(item);
    final aprendido = extra?.call(item) ?? 0;
    var nota = 1.0;
    var orden = b.gusto * 0.03 + aprendido;
    var fragmento = '';
    if (libre.isNotEmpty) {
      final enTitulo = max(
        consulta.nota(b.palabrasTitulo),
        consulta.iniciales(b.palabrasTitulo),
      );
      nota = max(consulta.nota(b.palabras), enTitulo);
      if (b.texto.contains(libre)) nota = 1;
      orden += enTitulo * 0.08;
      if (normalizar(b.titulo).startsWith(libre)) orden += 0.05;
      if (aprendido > 0) nota = max(nota, notaSegura);
    }
    for (final f in frases) {
      final r = b.enLetra(f.consulta);
      final exacta = b.letra.contains(f.texto);
      nota = min(nota, exacta ? 1 : r.nota * 0.99);
      if (fragmento.isEmpty) fragmento = r.fragmento;
    }
    puntuados.add((
      h: Hallazgo(
        item,
        nota,
        seguro: nota >= notaSegura,
        fragmento: fragmento,
      ),
      orden: nota + orden,
      i: i,
    ));
  }
  puntuados.sort((a, b) {
    // Primero lo seguro; dentro de cada grupo, lo más parecido
    if (a.h.seguro != b.h.seguro) return a.h.seguro ? -1 : 1;
    final c = b.orden.compareTo(a.orden);
    return c != 0 ? c : a.i.compareTo(b.i);
  });
  final buenos = [
    for (final p in puntuados)
      if (p.h.nota >= notaParecida) p.h,
  ];
  if (buenos.isNotEmpty) return buenos;
  // Nada se parece bastante: no se vacía, se muestra lo más cercano
  return [
    for (final p in puntuados.where((p) => p.h.nota > 0.15).take(5)) p.h,
  ];
}

List<T> filtrar<T>(
  List<T> items,
  Buscable Function(T) datos,
  String texto,
  List<Ficha> fichas,
  Set<String> conocidos,
) => [
  for (final h in buscar(items, datos, texto, fichas, conocidos)) h.item,
];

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
      final frase = Ficha(TipoFicha.letra, pendiente.valor);
      final n = universo.where((b) => cumpleFicha(b, frase, conocidos)).length;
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
