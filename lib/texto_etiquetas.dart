import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// =============================================================
//  TEXTO DE LAS ETIQUETAS (nombre, artista y álbum)
//  Algunos MP3 guardan el texto de formas que la librería lee al
//  revés, y "The" termina viéndose como caracteres chinos. Aquí se
//  leen esos tres datos directamente del archivo y, para el resto de
//  formatos, se repara el texto que llegue invertido.
//  Solo usa Dart puro (sin Flutter) para poder probarlo aparte.
// =============================================================

class TextosEtiqueta {
  const TextosEtiqueta({this.titulo, this.artista, this.album});

  final String? titulo;
  final String? artista;
  final String? album;
}

// Quita marcas invisibles y endereza el texto con los bytes invertidos
String? arreglarTexto(String? texto) {
  if (texto == null) return null;
  var limpio = texto
      .replaceAll('\u0000', '')
      .replaceAll('﻿', '')
      .replaceAll('￾', '')
      .trim();
  // Texto invertido: TODAS las letras quedan como 0xNN00. En un texto
  // chino o japonés de verdad eso no pasa. Con una sola letra no se toca.
  final unidades = limpio.codeUnits;
  if (unidades.length >= 2 && unidades.every((u) => u & 0xFF == 0)) {
    limpio = String.fromCharCodes(unidades.map((u) => u >> 8)).trim();
  }
  return limpio;
}

// Lee nombre, artista y álbum de la etiqueta ID3v2 de un archivo.
// Devuelve null si el archivo no tiene esa etiqueta o está dañada.
TextosEtiqueta? leerTextosId3(File archivo) {
  RandomAccessFile? f;
  try {
    f = archivo.openSync();
    final cabecera = f.readSync(10);
    if (cabecera.length < 10 ||
        cabecera[0] != 0x49 ||
        cabecera[1] != 0x44 ||
        cabecera[2] != 0x33) {
      return null;
    }
    final version = cabecera[3];
    if (version < 2 || version > 4) return null;
    final banderas = cabecera[5];
    final total = _entero(cabecera, 6, 4, bits: 7);
    if (total <= 0 || total > f.lengthSync()) return null;

    var datos = f.readSync(total);
    // "Unsynchronisation": en 2.2 y 2.3 afecta a toda la etiqueta
    if (version < 4 && banderas & 0x80 != 0) datos = _resincronizar(datos);

    var i = 0;
    if (version > 2 && banderas & 0x40 != 0 && datos.length >= 4) {
      // Cabecera extendida: se salta
      i = version == 4
          ? _entero(datos, 0, 4, bits: 7)
          : _entero(datos, 0, 4) + 4;
    }

    final largoId = version == 2 ? 3 : 4;
    final largoCabecera = version == 2 ? 6 : 10;
    String? titulo, artista, album;

    while (i >= 0 && i + largoCabecera <= datos.length) {
      if (datos[i] == 0) break; // relleno
      final id = String.fromCharCodes(datos, i, i + largoId);
      final largo = _entero(datos, i + largoId, largoId,
          bits: version == 4 ? 7 : 8);
      final banderasMarco = version == 2 ? 0 : datos[i + 9];
      final inicio = i + largoCabecera;
      final fin = inicio + largo;
      if (largo < 0 || fin > datos.length) break;
      i = fin;

      final esTitulo = id == 'TIT2' || id == 'TT2';
      final esArtista = id == 'TPE1' || id == 'TP1';
      final esAlbum = id == 'TALB' || id == 'TAL';
      if (!esTitulo && !esArtista && !esAlbum) continue;

      var marco = Uint8List.sublistView(datos, inicio, fin);
      if (version == 4) {
        if (banderasMarco & 0x0C != 0) continue; // comprimido o cifrado
        if (banderasMarco & 0x01 != 0 && marco.length >= 4) {
          marco = Uint8List.sublistView(marco, 4); // indicador de tamaño
        }
        if (banderasMarco & 0x02 != 0 || banderas & 0x80 != 0) {
          marco = _resincronizar(marco);
        }
      } else if (banderasMarco & 0xC0 != 0) {
        continue;
      }

      final texto = arreglarTexto(_decodificar(marco));
      if (texto == null || texto.isEmpty) continue;
      if (esTitulo) titulo = texto;
      if (esArtista) artista = texto;
      if (esAlbum) album = texto;
    }
    return TextosEtiqueta(titulo: titulo, artista: artista, album: album);
  } catch (_) {
    return null;
  } finally {
    f?.closeSync();
  }
}

int _entero(Uint8List b, int desde, int cuantos, {int bits = 8}) {
  var n = 0;
  for (var i = desde; i < desde + cuantos; i++) {
    n = (n << bits) | (b[i] & ((1 << bits) - 1));
  }
  return n;
}

// Quita el 00 que se inserta después de cada FF
Uint8List _resincronizar(Uint8List b) {
  final salida = BytesBuilder();
  for (var i = 0; i < b.length; i++) {
    salida.addByte(b[i]);
    if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return salida.takeBytes();
}

// El primer byte del marco dice cómo está escrito el texto
String _decodificar(Uint8List marco) {
  if (marco.isEmpty) return '';
  final tipo = marco[0];
  final b = Uint8List.sublistView(marco, 1);

  if (tipo == 1 || tipo == 2) {
    // UTF-16. La marca inicial (BOM) manda; el tipo 2 sin marca es BE
    var i = 0;
    bool? grande;
    while (i + 1 < b.length) {
      if (b[i] == 0xFF && b[i + 1] == 0xFE) {
        grande = false;
      } else if (b[i] == 0xFE && b[i + 1] == 0xFF) {
        grande = true;
      } else {
        break;
      }
      i += 2;
    }
    // Tipo 1 sin marca (archivo mal hecho): se mira dónde caen los ceros
    grande ??= tipo == 2 || (i + 1 < b.length && b[i] == 0);
    final unidades = <int>[];
    for (; i + 1 < b.length; i += 2) {
      final u = grande ? (b[i] << 8) | b[i + 1] : (b[i + 1] << 8) | b[i];
      if (u == 0) break;
      unidades.add(u);
    }
    return String.fromCharCodes(unidades);
  }

  final cero = b.indexOf(0);
  final util = cero < 0 ? b : Uint8List.sublistView(b, 0, cero);
  // El tipo 0 debería ser Latin-1, pero muchos programas meten UTF-8
  try {
    return utf8.decode(util);
  } catch (_) {
    return latin1.decode(util);
  }
}
