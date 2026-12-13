import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'busqueda.dart';

// =============================================================
//  SPOTIFY: datos exactos de la canción y su portada
//  Usa el flujo "Client Credentials" (no pide iniciar sesión).
//  Necesitas un Client ID y un Client Secret de
//  https://developer.spotify.com/dashboard
//  Se escriben en Opciones > Spotify y se guardan solo en el teléfono.
//  (Opcional: compilar con --dart-define=SPOTIFY_CLIENT_ID=... y
//   --dart-define=SPOTIFY_CLIENT_SECRET=... para dejarlos de fábrica)
// =============================================================

const _claveId = 'spotifyClientId';
const _claveSecreto = 'spotifyClientSecret';
const _idDeFabrica = String.fromEnvironment('SPOTIFY_CLIENT_ID');
const _secretoDeFabrica = String.fromEnvironment('SPOTIFY_CLIENT_SECRET');

class PistaSpotify {
  const PistaSpotify({
    required this.titulo,
    required this.artistas,
    required this.album,
    required this.duracion,
    required this.portadaUrl,
  });

  final String titulo;
  final List<String> artistas;
  final String album;
  final int duracion; // segundos
  final String? portadaUrl; // la imagen más grande (normalmente 640x640)

  String get artista => artistas.isEmpty ? '' : artistas.first;
  String get artistasJuntos => artistas.join(', ');
}

// Palabras que delatan pistas que no son la original
const _versionesRaras = [
  'live', 'remix', 'karaoke', 'instrumental', 'cover', 'sped up', 'slowed',
  'acoustic', 'nightcore', 'reverb', '8d', 'demo', 'mix',
];
// Álbumes de tributo / karaoke que Spotify llena de copias
const _albumesRaros = [
  'karaoke', 'tribute', 'made famous', 'originally performed', 'lullaby',
  'lullabies', 'cover', 'covers', 'workout',
];

bool _frase(String texto, String frase) => ' $texto '.contains(' $frase ');

PistaSpotify? _aPista(Map<String, dynamic> item) {
  try {
    final album = (item['album'] as Map?)?.cast<String, dynamic>() ?? const {};
    final imagenes = (album['images'] as List?) ?? const [];
    String? portada;
    var mayor = -1;
    for (final i in imagenes) {
      final m = (i as Map).cast<String, dynamic>();
      final ancho = (m['width'] as num?)?.toInt() ?? 0;
      if (ancho > mayor && m['url'] is String) {
        mayor = ancho;
        portada = m['url'] as String;
      }
    }
    final artistas = [
      for (final a in (item['artists'] as List? ?? const []))
        ((a as Map)['name'] as String?) ?? '',
    ].where((a) => a.isNotEmpty).toList();
    return PistaSpotify(
      titulo: (item['name'] as String?) ?? '',
      artistas: artistas,
      album: (album['name'] as String?) ?? '',
      duracion: (((item['duration_ms'] as num?) ?? 0) / 1000).round(),
      portadaUrl: portada,
    );
  } catch (_) {
    return null;
  }
}

// Elige, entre los resultados de Spotify, la pista que de verdad es.
// estricto: se usa cuando el usuario pegó un enlace (no se quiere cambiar
// su canción por otra): exige que la duración coincida.
PistaSpotify? elegirPista(
  List<Map<String, dynamic>> items, {
  String? artista,
  String? cancion,
  String? consulta,
  int duracionRef = 0,
  bool estricto = false,
}) {
  final nCancion = normalizar(tituloBase(cancion ?? ''));
  final nArtista = normalizar(artista ?? '');
  final nConsulta = normalizar(consulta ?? '');
  final referencia = '$nConsulta $nCancion $nArtista';

  PistaSpotify? mejor;
  var mejorPuntos = -1 << 30;
  for (var i = 0; i < items.length; i++) {
    final pista = _aPista(items[i]);
    if (pista == null || pista.titulo.isEmpty || pista.portadaUrl == null) {
      continue;
    }
    final titulo = normalizar(tituloBase(pista.titulo));
    final artistas = pista.artistas.map(normalizar).toList();
    final album = normalizar(pista.album);
    var puntos = -i;

    if (nCancion.isNotEmpty) {
      if (titulo == nCancion) {
        puntos += 60;
      } else if (titulo.contains(nCancion) || nCancion.contains(titulo)) {
        puntos += 35;
      } else {
        puntos += (40 * parecido(titulo, nCancion)).round() - 20;
      }
    }
    if (nArtista.isNotEmpty) {
      if (artistas.any((a) => a == nArtista)) {
        puntos += 40;
      } else if (artistas.any((a) => a.contains(nArtista) || nArtista.contains(a))) {
        puntos += 25;
      } else {
        puntos -= 40;
      }
    }
    if (nCancion.isEmpty && nArtista.isEmpty && nConsulta.isNotEmpty) {
      // Texto libre: cuántas palabras de lo escrito aparecen en artista + título
      final todo = '$titulo ${artistas.join(' ')}';
      puntos += (100 * parecido(nConsulta, todo)).round() - 40;
    }
    if (duracionRef > 0 && pista.duracion > 0) {
      final d = (pista.duracion - duracionRef).abs();
      if (d <= 3) {
        puntos += 30;
      } else if (d <= 8) {
        puntos += 10;
      } else {
        puntos -= estricto ? 200 : 20;
      }
    }
    for (final rara in _versionesRaras) {
      if (_frase(titulo, rara) && !_frase(referencia, rara)) puntos -= 40;
    }
    for (final rara in _albumesRaros) {
      if (_frase(album, rara) && !_frase(referencia, rara)) puntos -= 60;
    }

    if (puntos > mejorPuntos) {
      mejorPuntos = puntos;
      mejor = pista;
    }
  }
  final minimo = estricto ? 90 : 60;
  final sabeAlgo = nCancion.isNotEmpty || nArtista.isNotEmpty;
  return (mejor != null && (mejorPuntos >= minimo || (!sabeAlgo && mejorPuntos >= 25)))
      ? mejor
      : null;
}

class Spotify {
  Spotify._();
  static final Spotify instancia = Spotify._();

  String? _token;
  DateTime _vence = DateTime.fromMillisecondsSinceEpoch(0);

  // Último problema (para avisar en pantalla: "credenciales inválidas", etc.)
  String? ultimoError;

  Future<({String id, String secreto})?> credenciales() async {
    final prefs = await SharedPreferences.getInstance();
    final id = (prefs.getString(_claveId) ?? _idDeFabrica).trim();
    final secreto = (prefs.getString(_claveSecreto) ?? _secretoDeFabrica).trim();
    if (id.isEmpty || secreto.isEmpty) return null;
    return (id: id, secreto: secreto);
  }

  Future<bool> configurado() async => await credenciales() != null;

  Future<void> guardarCredenciales(String id, String secreto) async {
    final prefs = await SharedPreferences.getInstance();
    if (id.trim().isEmpty || secreto.trim().isEmpty) {
      await prefs.remove(_claveId);
      await prefs.remove(_claveSecreto);
    } else {
      await prefs.setString(_claveId, id.trim());
      await prefs.setString(_claveSecreto, secreto.trim());
    }
    _token = null;
    ultimoError = null;
  }

  Future<String?> _obtenerToken(http.Client cliente, {bool forzar = false}) async {
    if (!forzar && _token != null && DateTime.now().isBefore(_vence)) {
      return _token;
    }
    final c = await credenciales();
    if (c == null) return null;
    final basico = base64Encode(utf8.encode('${c.id}:${c.secreto}'));
    final respuesta = await cliente.post(
      Uri.https('accounts.spotify.com', '/api/token'),
      headers: {'Authorization': 'Basic $basico'},
      body: {'grant_type': 'client_credentials'},
    ).timeout(const Duration(seconds: 10));
    if (respuesta.statusCode != 200) {
      ultimoError = respuesta.statusCode == 400 || respuesta.statusCode == 401
          ? 'Spotify rechazó el Client ID o el Client Secret'
          : 'Spotify respondió ${respuesta.statusCode}';
      _token = null;
      return null;
    }
    final datos = jsonDecode(utf8.decode(respuesta.bodyBytes)) as Map<String, dynamic>;
    _token = datos['access_token'] as String?;
    final segundos = (datos['expires_in'] as num?)?.toInt() ?? 3600;
    _vence = DateTime.now().add(Duration(seconds: segundos - 60));
    return _token;
  }

  Future<List<Map<String, dynamic>>> _buscar(http.Client cliente, String q) async {
    Future<http.Response> pedir(String token) => cliente.get(
          // Spotify (2026): el máximo por búsqueda es 10
          Uri.https('api.spotify.com', '/v1/search', {
            'q': q,
            'type': 'track',
            'limit': '10',
          }),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 10));

    var token = await _obtenerToken(cliente);
    if (token == null) return const [];
    var respuesta = await pedir(token);
    if (respuesta.statusCode == 401) {
      token = await _obtenerToken(cliente, forzar: true);
      if (token == null) return const [];
      respuesta = await pedir(token);
    }
    if (respuesta.statusCode != 200) {
      ultimoError = respuesta.statusCode == 429
          ? 'Spotify pide esperar un poco (demasiadas búsquedas)'
          : 'Spotify respondió ${respuesta.statusCode}';
      return const [];
    }
    final datos = jsonDecode(utf8.decode(respuesta.bodyBytes)) as Map<String, dynamic>;
    final lista = ((datos['tracks'] as Map?)?['items'] as List?) ?? const [];
    return [for (final i in lista) (i as Map).cast<String, dynamic>()];
  }

  // Busca la pista exacta. Si no hay credenciales o no hay coincidencia segura
  // devuelve null (la descarga sigue con los datos de YouTube).
  Future<PistaSpotify?> buscarPista({
    String? artista,
    String? cancion,
    String? texto,
    int duracionRef = 0,
    bool estricto = false,
  }) async {
    if (!await configurado()) return null;
    final cliente = http.Client();
    try {
      ultimoError = null;
      String limpio(String s) => s.replaceAll('"', ' ').trim();
      final consultas = <String>[
        if (artista != null && cancion != null) ...[
          'track:"${limpio(tituloBase(cancion))}" artist:"${limpio(artista)}"',
          '${limpio(artista)} ${limpio(tituloBase(cancion))}',
        ] else if (texto != null)
          limpio(texto),
      ];
      for (final q in consultas) {
        final items = await _buscar(cliente, q);
        final pista = elegirPista(
          items,
          artista: artista,
          cancion: cancion,
          consulta: texto ?? '${artista ?? ''} ${cancion ?? ''}',
          duracionRef: duracionRef,
          estricto: estricto,
        );
        if (pista != null) return pista;
      }
      return null;
    } catch (e) {
      ultimoError = 'No se pudo hablar con Spotify';
      return null;
    } finally {
      cliente.close();
    }
  }

  // Baja la imagen de la portada (JPEG). null si falla.
  Future<Uint8List?> descargarPortada(String url) async {
    final cliente = http.Client();
    try {
      final respuesta =
          await cliente.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
      if (respuesta.statusCode != 200 || respuesta.bodyBytes.length < 1000) {
        return null;
      }
      return respuesta.bodyBytes;
    } catch (_) {
      return null;
    } finally {
      cliente.close();
    }
  }
}
