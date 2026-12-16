import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'lrc.dart';
import 'texto_etiquetas.dart';

// =============================================================
//  LETRAS (formato .lrc)
// =============================================================
// Lee bytes como texto: primero UTF-8, si falla usa Latin-1
String decodificarTexto(List<int> bytes) {
  String texto;
  try {
    texto = utf8.decode(bytes);
  } catch (_) {
    texto = latin1.decode(bytes);
  }
  return texto.replaceFirst('\uFEFF', ''); // quita la marca BOM
}

List<LineaLetra> leerLrcDeArchivo(String ruta) {
  try {
    final archivo = File(ruta);
    if (archivo.existsSync()) {
      return parsearLrc(decodificarTexto(archivo.readAsBytesSync()));
    }
  } catch (_) {
    // Si falla, simplemente no hay letra
  }
  return const [];
}

// Busca un .lrc con el mismo nombre que el audio (cancion.mp3 -> cancion.lrc)
List<LineaLetra> buscarLrcJunto(String ruta) {
  final base = ruta.replaceAll(RegExp(r'\.[^.\\/]+$'), '');
  return leerLrcDeArchivo('$base.lrc');
}

// =============================================================
//  DATOS DE UNA CANCIÓN (sacados de la metadata del archivo)
// =============================================================
class Cancion {
  const Cancion({
    required this.ruta,
    required this.titulo,
    required this.artista,
    this.album = '',
    this.portada,
    this.letra = const [],
    this.duracion = 0,
  });

  final String ruta; // dónde está el archivo
  final String titulo;
  final String artista;
  final String album; // '' = sin álbum
  final Uint8List? portada; // la imagen en bytes (null = no tiene)
  final List<LineaLetra> letra; // vacía = sin letra
  final int duracion; // segundos (0 = no se sabe)

  Cancion conLetra(List<LineaLetra> nueva) => Cancion(
        ruta: ruta,
        titulo: titulo,
        artista: artista,
        album: album,
        portada: portada,
        letra: nueva,
        duracion: duracion,
      );
}

// Lee la metadata de un archivo. Si no tiene etiquetas, intenta
// sacar "Artista - Título" del nombre del archivo.
Cancion leerCancion(String ruta) {
  final archivo = ruta.split(RegExp(r'[\\/]')).last;
  final sinExtension = archivo.replaceAll(RegExp(r'\.[^.]+$'), '');

  String tituloDelNombre = sinExtension;
  String? artistaDelNombre;
  final partes = sinExtension.split(' - ');
  if (partes.length >= 2) {
    artistaDelNombre = partes.first.trim();
    tituloDelNombre = partes.sublist(1).join(' - ').trim();
  }

  String? titulo;
  String? artista;
  String? album;
  Uint8List? portada;
  var duracion = 0;
  try {
    // Nombre, artista y álbum se leen aparte: ver texto_etiquetas.dart
    final textos = leerTextosId3(File(ruta));
    titulo = textos?.titulo;
    artista = textos?.artista;
    album = textos?.album;
    final datos = readMetadata(File(ruta), getImage: true);
    titulo ??= arreglarTexto(datos.title);
    artista ??= arreglarTexto(datos.artist);
    album ??= arreglarTexto(datos.album);
    duracion = datos.duration?.inSeconds ?? 0;
    if (datos.pictures.isNotEmpty) portada = datos.pictures.first.bytes;
  } catch (_) {
    // Archivo sin etiquetas o formato raro: usamos el nombre del archivo
  }

  bool vacio(String? texto) => texto == null || texto.trim().isEmpty;

  return Cancion(
    ruta: ruta,
    titulo: vacio(titulo) ? tituloDelNombre : titulo!.trim(),
    artista: vacio(artista)
        ? (artistaDelNombre ?? 'Artista desconocido')
        : artista!.trim(),
    album: vacio(album) ? '' : album!.trim(),
    portada: portada,
    letra: buscarLrcJunto(ruta),
    duracion: duracion,
  );
}

// Lee varias canciones en "segundo plano" (otro hilo) para que la
// ventana no se congele mientras saca las portadas.
Future<List<Cancion>> leerEnSegundoPlano(List<String> rutas) {
  return Isolate.run(() => rutas.map(leerCancion).toList());
}

// 185 segundos -> "3:05"
String formato(Duration d) {
  final segundos = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '${d.inMinutes}:$segundos';
}

// 1.0 -> "1x", 1.25 -> "1.25x"
String formatoVelocidad(double v) {
  final texto = v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  return '${texto}x';
}

String textoCanciones(int n) => n == 1 ? '1 canción' : '$n canciones';

// =============================================================
//  CARPETA PROPIA: Android no deja guardar la ruta original de
//  un archivo elegido, así que copiamos cada canción a la app.
// =============================================================
const extensionesAudio = ['mp3', 'wav', 'm4a', 'flac', 'ogg'];

Future<Directory> carpetaMusica() async {
  final base = await getApplicationDocumentsDirectory();
  return Directory('${base.path}/musica').create(recursive: true);
}

// "cancion.mp3" -> "cancion"
String sinExtension(String ruta) =>
    ruta.replaceAll(RegExp(r'\.[^.\\/]+$'), '');

// Copia un archivo elegido y devuelve su ruta definitiva
// Dónde va la copia de un archivo y si ya la teníamos.
// Mismo nombre y mismo tamaño = ya la teníamos.
// Mismo nombre pero otro tamaño = es otra canción: "nombre (2).mp3"
(File, bool) destinoEnLaApp(Directory carpeta, String nombre, int? tamano) {
  final base = sinExtension(nombre);
  final extension = nombre.substring(base.length); // incluye el punto
  final esLetra = extension.toLowerCase() == '.lrc';

  var destino = File('${carpeta.path}/$nombre');
  var numero = 2;
  while (!esLetra && destino.existsSync()) {
    if (destino.lengthSync() == tamano) return (destino, true);
    destino = File('${carpeta.path}/$base ($numero)$extension');
    numero++;
  }
  return (destino, false);
}

Future<String> copiarALaApp(PlatformFile elegido, Directory carpeta) async {
  final tamano = await elegido.length();
  final (destino, yaEstaba) = destinoEnLaApp(carpeta, elegido.name, tamano);
  if (yaEstaba) return destino.path;

  // Se copia a un archivo temporal para no dejar canciones a medias
  final parcial = File('${destino.path}.part');
  final salida = parcial.openWrite();
  try {
    await salida.addStream(elegido.readAsByteStream());
  } finally {
    await salida.close();
  }
  await parcial.rename(destino.path);
  return destino.path;
}

// =============================================================
//  PLAYLIST (lista que crea el usuario)
// =============================================================
class Playlist {
  Playlist({
    required this.id,
    required this.nombre,
    this.descripcion = '',
    List<String>? rutas,
  }) : rutas = rutas ?? [];

  final String id;
  final String nombre;
  final String descripcion;
  final List<String> rutas; // rutas de los archivos, en orden (el orden "personalizado")

  // Cuándo se creó (el id es la hora de creación; 0 si no se sabe)
  int get creada => int.tryParse(id) ?? 0;

  Map<String, dynamic> aJson() => {
        'id': id,
        'nombre': nombre,
        'descripcion': descripcion,
        'rutas': rutas,
      };

  factory Playlist.deJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        nombre: j['nombre'] as String,
        descripcion: (j['descripcion'] as String?) ?? '',
        rutas: List<String>.from(j['rutas'] as List),
      );
}
