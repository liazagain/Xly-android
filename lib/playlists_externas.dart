import 'dart:convert';

import 'busqueda.dart';

// =============================================================
//  PLAYLISTS DE SPOTIFY Y YOUTUBE MUSIC (solo Dart, sin Flutter)
//  Reconoce los enlaces y convierte lo que devuelven Spotify y
//  yt-dlp en una lista de canciones (título + artista). Aquí NO
//  se baja audio: solo se leen los nombres; cada canción se
//  busca y se descarga después con la cola normal de descargas.
// =============================================================

enum FuentePlaylist { spotify, youtubeMusic }

extension NombreFuente on FuentePlaylist {
  String get nombre => switch (this) {
        FuentePlaylist.spotify => 'Spotify',
        FuentePlaylist.youtubeMusic => 'YouTube Music',
      };
}

class EnlacePlaylist {
  const EnlacePlaylist({
    required this.fuente,
    required this.tipo,
    required this.id,
    required this.uri,
    this.corto = false,
  });

  final FuentePlaylist fuente;
  final String tipo; // 'playlist' o 'album'
  final String id;
  final Uri uri; // enlace limpio listo para usar
  final bool corto; // enlace tipo spotify.link: hay que abrirlo para saber cuál es
}

class PistaExterna {
  const PistaExterna({
    required this.titulo,
    required this.artista,
    this.duracion = 0,
    this.url,
  });

  final String titulo;
  final String artista; // el artista principal
  final int duracion; // segundos (0 = no se sabe)
  final String? url; // solo YouTube: el video exacto de la playlist

  String get texto => artista.isEmpty ? titulo : '$artista - $titulo';
}

class PlaylistExterna {
  const PlaylistExterna({
    required this.nombre,
    required this.fuente,
    required this.pistas,
    this.truncada = false,
  });

  final String nombre;
  final FuentePlaylist fuente;
  final List<PistaExterna> pistas;
  final bool truncada; // Spotify solo muestra las primeras 100
}

// =============================================================
//  RECONOCER ENLACES
// =============================================================

final _idSpotify = RegExp(r'^[A-Za-z0-9]{16,32}$');

// Devuelve el enlace de playlist/álbum si el texto lo es; null si es otra cosa
// (una canción suelta, una búsqueda por nombre, etc.)
EnlacePlaylist? reconocerEnlacePlaylist(String texto) {
  var t = texto.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;

  // spotify:playlist:ID  /  spotify:album:ID
  final uriSpotify = RegExp(r'^spotify:(playlist|album):([A-Za-z0-9]+)$').firstMatch(t);
  if (uriSpotify != null && _idSpotify.hasMatch(uriSpotify.group(2)!)) {
    return _spotify(uriSpotify.group(1)!, uriSpotify.group(2)!);
  }

  if (!t.contains('://')) {
    final conocido = RegExp(
      r'^(www\.|m\.|music\.|open\.|play\.)?(youtube\.com|spotify\.com|spotify\.link|spotify\.app\.link)',
      caseSensitive: false,
    );
    if (!conocido.hasMatch(t)) return null;
    t = 'https://$t';
  }
  final uri = Uri.tryParse(t);
  if (uri == null || !uri.hasScheme) return null;
  final host = uri.host.toLowerCase();

  // ---- Spotify ----
  if (host == 'open.spotify.com' || host == 'play.spotify.com') {
    final partes = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < partes.length - 1; i++) {
      final tipo = partes[i];
      if ((tipo == 'playlist' || tipo == 'album') && _idSpotify.hasMatch(partes[i + 1])) {
        return _spotify(tipo, partes[i + 1]);
      }
    }
    return null;
  }
  if (host == 'spotify.link' || host == 'spotify.app.link') {
    return EnlacePlaylist(
      fuente: FuentePlaylist.spotify,
      tipo: 'playlist',
      id: '',
      uri: uri,
      corto: true,
    );
  }

  // ---- YouTube / YouTube Music: solo enlaces de tipo /playlist?list= ----
  // (un video suelto que viene "dentro" de una lista sigue siendo un video)
  if (host == 'youtube.com' ||
      host == 'www.youtube.com' ||
      host == 'm.youtube.com' ||
      host == 'music.youtube.com') {
    if (uri.path == '/playlist') {
      final lista = uri.queryParameters['list'];
      if (lista != null && RegExp(r'^[A-Za-z0-9_-]{10,}$').hasMatch(lista)) {
        return EnlacePlaylist(
          fuente: FuentePlaylist.youtubeMusic,
          tipo: 'playlist',
          id: lista,
          uri: Uri.https('www.youtube.com', '/playlist', {'list': lista}),
        );
      }
    }
  }
  return null;
}

EnlacePlaylist _spotify(String tipo, String id) => EnlacePlaylist(
      fuente: FuentePlaylist.spotify,
      tipo: tipo,
      id: id,
      uri: Uri.https('open.spotify.com', '/$tipo/$id'),
    );

// Busca un enlace de playlist o álbum de Spotify dentro de un texto (la página
// a la que lleva un enlace corto lo trae escrito, a veces con % en vez de /)
EnlacePlaylist? buscarEnlaceSpotifyEnTexto(String texto) {
  final plano = texto.replaceAll('%2F', '/').replaceAll('%2f', '/').replaceAll(r'\/', '/');
  final m = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z-]+/)?(playlist|album)/([A-Za-z0-9]{16,32})',
  ).firstMatch(plano);
  if (m == null) return null;
  return _spotify(m.group(1)!, m.group(2)!);
}

// =============================================================
//  LEER LO QUE DEVUELVE SPOTIFY (página pública de "incrustar")
// =============================================================

String _limpiarEspacios(String s) =>
    s.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

Map<String, dynamic>? _buscarMapaConClave(Object? nodo, String clave) {
  if (nodo is Map) {
    if (nodo[clave] is List) return nodo.cast<String, dynamic>();
    for (final valor in nodo.values) {
      final r = _buscarMapaConClave(valor, clave);
      if (r != null) return r;
    }
  } else if (nodo is List) {
    for (final valor in nodo) {
      final r = _buscarMapaConClave(valor, clave);
      if (r != null) return r;
    }
  }
  return null;
}

// [html] es la página https://open.spotify.com/embed/playlist/ID.
// Lanza FormatException si Spotify cambió la página y no se encuentra la lista.
PlaylistExterna leerEmbedSpotify(String html, {String nombrePorDefecto = 'Playlist de Spotify'}) {
  final m = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (m == null) {
    throw const FormatException('Spotify cambió su página y no pude leer la lista');
  }
  final Object? datos;
  try {
    datos = jsonDecode(m.group(1)!);
  } catch (_) {
    throw const FormatException('Spotify cambió su página y no pude leer la lista');
  }
  final entidad = _buscarMapaConClave(datos, 'trackList');
  if (entidad == null) {
    throw const FormatException('No encontré canciones en esa lista (¿es privada?)');
  }
  final bruto = entidad['trackList'] as List;
  final pistas = <PistaExterna>[];
  for (final item in bruto) {
    if (item is! Map) continue;
    final titulo = _limpiarEspacios((item['title'] ?? '').toString());
    if (titulo.isEmpty) continue;
    final uriPista = (item['uri'] ?? '').toString();
    if (uriPista.isNotEmpty && !uriPista.startsWith('spotify:track:')) continue;
    final artistas = _limpiarEspacios((item['subtitle'] ?? '').toString());
    final ms = (item['duration'] as num?)?.toInt() ?? 0;
    pistas.add(PistaExterna(
      titulo: titulo,
      artista: artistas.isEmpty ? '' : artistaPrincipal(artistas),
      duracion: (ms / 1000).round(),
    ));
  }
  final nombre = _limpiarEspacios(
    (entidad['name'] ?? entidad['title'] ?? nombrePorDefecto).toString(),
  );
  return PlaylistExterna(
    nombre: nombre.isEmpty ? nombrePorDefecto : nombre,
    fuente: FuentePlaylist.spotify,
    pistas: pistas,
    // El modo "incrustar" de Spotify no da más de 100 canciones
    truncada: bruto.length >= 100,
  );
}

// =============================================================
//  LEER LO QUE DEVUELVE YT-DLP (YouTube / YouTube Music)
// =============================================================

// [datos] = {'nombre': ..., 'entradas': [{titulo, canal, duracion, url}, ...]}
PlaylistExterna leerListaYoutube(Map<String, dynamic> datos) {
  final pistas = <PistaExterna>[];
  for (final e in (datos['entradas'] as List? ?? const [])) {
    final item = (e as Map).cast<String, dynamic>();
    final tituloBruto = (item['titulo'] as String? ?? '').trim();
    final url = item['url'] as String?;
    if (tituloBruto.isEmpty || url == null || url.isEmpty) continue;
    // Videos borrados o privados: yt-dlp los lista con estos títulos
    if (RegExp(r'^\[(private|deleted|unavailable)[^\]]*\]$', caseSensitive: false)
        .hasMatch(tituloBruto)) {
      continue;
    }
    final canal = limpiarArtista((item['canal'] as String? ?? '').trim());
    final titulo = tituloBase(tituloBruto);
    // "Artista - Canción" en el título del video -> se separa
    final dividido = separarArtistaCancion(titulo);
    pistas.add(PistaExterna(
      titulo: dividido?.cancion ?? titulo,
      artista: artistaPrincipal(dividido?.artista ?? canal),
      duracion: (item['duracion'] as num?)?.toInt() ?? 0,
      url: url,
    ));
  }
  final nombre = (datos['nombre'] as String? ?? '').trim();
  return PlaylistExterna(
    nombre: nombre.isEmpty ? 'Playlist de YouTube' : nombre,
    fuente: FuentePlaylist.youtubeMusic,
    pistas: pistas,
  );
}

// =============================================================
//  ¿LA CANCIÓN YA ESTÁ? (comparación por artista + título)
// =============================================================

// Clave para saber si dos canciones son la misma aunque el título traiga
// "(feat. X)", "- Remastered" o el artista venga como "Artista - Topic"
String claveCancion(String artista, String titulo) =>
    '${normalizar(limpiarArtista(artistaPrincipal(artista)))}|${normalizar(tituloBase(titulo))}';
