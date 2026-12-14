import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'motor_descargas.dart';
import 'playlists_externas.dart';

// =============================================================
//  LEER UNA PLAYLIST DE SPOTIFY O YOUTUBE MUSIC
//  Solo se leen los nombres de las canciones (título y artista).
//  El audio nunca viene de Spotify: cada canción se busca y se
//  descarga después con la cola normal de descargas.
// =============================================================

// Un error con un mensaje listo para mostrarle a la persona
class ErrorPlaylist implements Exception {
  ErrorPlaylist(this.mensaje);
  final String mensaje;

  @override
  String toString() => mensaje;
}

const _agente = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

Future<PlaylistExterna> leerPlaylistExterna(EnlacePlaylist enlace) async {
  switch (enlace.fuente) {
    case FuentePlaylist.youtubeMusic:
      try {
        final datos = await MotorDescargas.instancia.playlist(enlace.uri.toString());
        final lista = leerListaYoutube(datos);
        if (lista.pistas.isEmpty) {
          throw ErrorPlaylist(
              'Esa lista no tiene canciones que se puedan leer (¿es privada o es un "Mix" automático?)');
        }
        return lista;
      } on ErrorPlaylist {
        rethrow;
      } catch (e) {
        throw ErrorPlaylist(
            'No pude leer la playlist de YouTube. Revisa que sea pública y que tengas internet.\n$e');
      }
    case FuentePlaylist.spotify:
      return _leerSpotify(enlace);
  }
}

Future<PlaylistExterna> _leerSpotify(EnlacePlaylist enlace) async {
  final cliente = http.Client();
  try {
    var e = enlace;
    if (e.corto) e = await _resolverCorto(cliente, e.uri);

    final pagina = Uri.https('open.spotify.com', '/embed/${e.tipo}/${e.id}');
    final respuesta = await cliente.get(pagina, headers: {
      'User-Agent': _agente,
      'Accept-Language': 'es,en;q=0.8',
    }).timeout(const Duration(seconds: 25));

    if (respuesta.statusCode == 404 || respuesta.statusCode == 403) {
      throw ErrorPlaylist(
          'Spotify no deja ver esa lista. Solo funcionan playlists y álbumes públicos');
    }
    if (respuesta.statusCode != 200) {
      throw ErrorPlaylist('Spotify respondió con el error ${respuesta.statusCode}');
    }
    final lista = leerEmbedSpotify(
      utf8.decode(respuesta.bodyBytes, allowMalformed: true),
      nombrePorDefecto: e.tipo == 'album' ? 'Álbum de Spotify' : 'Playlist de Spotify',
    );
    if (lista.pistas.isEmpty) {
      throw ErrorPlaylist('Esa lista de Spotify no tiene canciones');
    }
    return lista;
  } on ErrorPlaylist {
    rethrow;
  } on FormatException catch (e) {
    throw ErrorPlaylist(
        '${e.message}.\nPuedes pegar las canciones una por una como "artista - canción"');
  } on TimeoutException {
    throw ErrorPlaylist('Spotify tardó demasiado en responder. Intenta de nuevo');
  } on SocketException {
    throw ErrorPlaylist('No se pudo conectar con Spotify. Revisa tu internet');
  } on http.ClientException {
    throw ErrorPlaylist('No se pudo conectar con Spotify. Revisa tu internet');
  } finally {
    cliente.close();
  }
}

// spotify.link/xxxx -> la playlist o álbum real. Se siguen las redirecciones a
// mano; si la última página trae el enlace escrito adentro, se busca ahí.
Future<EnlacePlaylist> _resolverCorto(http.Client cliente, Uri inicio) async {
  var actual = inicio;
  for (var salto = 0; salto < 6; salto++) {
    final pedido = http.Request('GET', actual)
      ..followRedirects = false
      ..headers['User-Agent'] = _agente;
    final res = await cliente.send(pedido).timeout(const Duration(seconds: 20));
    final destino = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && destino != null) {
      actual = actual.resolve(destino);
      final directo = reconocerEnlacePlaylist(actual.toString());
      if (directo != null && !directo.corto) return directo;
      final dentro = buscarEnlaceSpotifyEnTexto(actual.toString());
      if (dentro != null) return dentro;
      continue;
    }
    final cuerpo = await res.stream.bytesToString();
    final dentro = buscarEnlaceSpotifyEnTexto(cuerpo);
    if (dentro != null) return dentro;
    break;
  }
  throw ErrorPlaylist(
      'No pude abrir ese enlace corto de Spotify. Copia el enlace completo de la playlist '
      '(Compartir > Copiar enlace)');
}
