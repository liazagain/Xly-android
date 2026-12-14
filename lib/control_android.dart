import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';

import 'main.dart';

// =============================================================
//  SEGUNDO PLANO (Android): reemplaza a la bandeja de Windows.
//  Publica lo que suena en una notificación y recibe los botones
//  de la notificación, la pantalla bloqueada y los audífonos.
// =============================================================
class ControlAndroid extends BaseAudioHandler with SeekHandler {
  ControlAndroid(this.r, this.sesion, this.temporal) {
    r.addListener(_publicar);

    // Llamadas, alarmas, otras apps que usan el audio...
    sesion.interruptionEventStream.listen((evento) {
      final bajar = evento.type == AudioInterruptionType.duck;
      if (evento.begin) {
        if (bajar) {
          r.player.setVolume(r.volumen * 0.3);
        } else if (r.sonando) {
          _pausadoPorInterrupcion = true;
          r.pausar();
        }
      } else {
        if (bajar) {
          r.player.setVolume(r.volumen);
        } else if (_pausadoPorInterrupcion &&
            evento.type == AudioInterruptionType.pause) {
          r.reanudar();
        }
        _pausadoPorInterrupcion = false;
      }
    });

    // Se desconectaron los audífonos: pausa para que no suene en voz alta
    sesion.becomingNoisyEventStream.listen((_) => r.pausar());
  }

  final Reproductor r;
  final AudioSession sesion;
  final Directory temporal;

  bool _pausadoPorInterrupcion = false;
  bool _apagado = false; // true después de "Salir"

  // Lo último que se le contó a Android (para no repetirlo a cada rato)
  String? _clave;
  Duration _posicionAvisada = Duration.zero;
  DateTime _horaAviso = DateTime.now();
  bool _sonabaAntes = false;

  void _publicar() {
    if (_apagado && !r.sonando) return;
    _apagado = false;

    final c = r.cancionActual;
    final clave = '${c?.ruta}|${r.sonando}|${r.termino}|${r.velocidad}|'
        '${r.duracion.inSeconds}';

    // El reproductor avisa muchas veces por segundo. Android calcula solo el
    // avance, así que solo avisamos si algo cambió o si hubo un salto.
    final pasado = DateTime.now().difference(_horaAviso);
    final esperada = _posicionAvisada +
        (_sonabaAntes ? pasado * r.velocidad : Duration.zero);
    final salto = (r.posicion - esperada).inMilliseconds.abs() > 1500;
    if (clave == _clave && !salto) return;

    _clave = clave;
    _posicionAvisada = r.posicion;
    _horaAviso = DateTime.now();
    if (r.sonando && !_sonabaAntes) sesion.setActive(true); // pide el audio
    _sonabaAntes = r.sonando;

    mediaItem.add(c == null
        ? null
        : MediaItem(
            id: c.ruta,
            title: c.titulo,
            artist: c.artista,
            album: c.album.isEmpty ? null : c.album,
            duration: r.duracion,
            artUri: _portadaComoArchivo(c),
          ));

    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        r.sonando ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: c == null
          ? AudioProcessingState.idle
          : r.termino
              ? AudioProcessingState.completed
              : AudioProcessingState.ready,
      playing: r.sonando,
      updatePosition: r.posicion,
      speed: r.velocidad,
    ));
  }

  // La notificación no acepta bytes: necesita un archivo con la portada
  Uri? _portadaComoArchivo(Cancion c) {
    final bytes = c.portada;
    if (bytes == null) return null;
    try {
      final archivo = File('${temporal.path}/portada_${c.ruta.hashCode}.img');
      if (!archivo.existsSync()) archivo.writeAsBytesSync(bytes);
      return archivo.uri;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> play() => r.reanudar();

  @override
  Future<void> pause() => r.pausar();

  @override
  Future<void> seek(Duration position) => r.buscar(position);

  @override
  Future<void> skipToNext() => r.siguiente();

  @override
  Future<void> skipToPrevious() => r.anterior();

  @override
  Future<void> stop() async {
    _apagado = true;
    _clave = null;
    await r.pausar();
    await super.stop(); // quita la notificación
  }
}

// Botón "Salir": detiene la música y cierra la app
Future<void> salirDeVerdad(Reproductor r) async {
  await control.stop();
  await SystemNavigator.pop();
}
