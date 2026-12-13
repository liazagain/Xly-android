import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

// =============================================================
//  ETIQUETAS Y PORTADA (se escriben dentro del archivo de audio)
//  audio_metadata_reader puede escribir en MP3, M4A y FLAC.
//  OGG/Opus solo se pueden leer: ahí queda la portada de YouTube.
// =============================================================

bool puedeEscribirEtiquetas(String ruta) {
  final punto = ruta.lastIndexOf('.');
  if (punto < 0) return false;
  return const ['mp3', 'm4a', 'flac'].contains(ruta.substring(punto + 1).toLowerCase());
}

// Escribe título, artista, álbum y portada. Devuelve true si se escribió.
// Es síncrona (lee y reescribe el archivo): desde la app usa
// escribirEtiquetasAparte.
bool escribirEtiquetas(
  String ruta, {
  String? titulo,
  String? artista,
  String? album,
  Uint8List? portada,
}) {
  if (!puedeEscribirEtiquetas(ruta)) return false;
  try {
    updateMetadata(File(ruta), (m) {
      if (titulo != null && titulo.isNotEmpty) m.setTitle(titulo);
      if (artista != null && artista.isNotEmpty) m.setArtist(artista);
      if (album != null && album.isNotEmpty) m.setAlbum(album);
      if (portada != null) {
        m.setPictures([Picture(portada, 'image/jpeg', PictureType.coverFront)]);
      }
    });
    return true;
  } catch (_) {
    // Si algo falla el archivo queda como estaba (la escritura es atómica)
    return false;
  }
}

// Duración del archivo en segundos (0 = no se pudo leer). Desde la app usa duracionAparte.
int duracionDeArchivo(String ruta) {
  try {
    return readMetadata(File(ruta), getImage: false).duration?.inSeconds ?? 0;
  } catch (_) {
    return 0;
  }
}

// ---------- en segundo plano (otro hilo) ----------
// Isolate.run tiene que llamarse desde funciones sueltas como estas. Si se
// llama dentro de un método, Dart intenta copiar al otro hilo también lo que
// rodea al método (el gestor, el reproductor...) y falla con
// "_RemoteRunner". Aquí solo se pueden copiar los parámetros.

Future<bool> escribirEtiquetasAparte(
  String ruta, {
  String? titulo,
  String? artista,
  String? album,
  Uint8List? portada,
}) =>
    Isolate.run(() => escribirEtiquetas(
          ruta,
          titulo: titulo,
          artista: artista,
          album: album,
          portada: portada,
        ));

Future<int> duracionAparte(String ruta) =>
    Isolate.run(() => duracionDeArchivo(ruta));
