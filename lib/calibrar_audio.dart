import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Playlist;
import 'package:path_provider/path_provider.dart';

import 'main.dart';

// =============================================================
//  RETRASO DE AUDÍFONOS
//  Dos rondas de pitidos a destiempo: con el altavoz y con los
//  audífonos. Se toca al oír cada uno; la diferencia entre rondas
//  es el retraso (así se descuenta el tiempo de reacción).
// =============================================================
const _pitidos = 7;
const _minimoToques = 4;
const _muestras = 22050; // por segundo

class PantallaCalibrar extends StatefulWidget {
  const PantallaCalibrar({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaCalibrar> createState() => _PantallaCalibrarState();
}

class _PantallaCalibrarState extends State<PantallaCalibrar> {
  final _player = Player();
  final _reloj = Stopwatch();
  final _azar = Random();
  int _ronda = 0; // 0 = altavoz, 1 = audífonos, 2 = terminado
  bool _sonando = false;
  List<int> _tiempos = []; // cuándo suena cada pitido (ms)
  final Map<int, int> _toques = {}; // pitido -> demora del toque (ms)
  int _altavoz = 0;
  String _aviso = '';
  Timer? _fin;

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    if (r.sonando) r.playPausa();
  }

  @override
  void dispose() {
    _fin?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _empezarRonda() async {
    // Separaciones distintas cada vez: así no se puede adivinar el ritmo
    var t = 1500;
    _tiempos = [
      for (var i = 0; i < _pitidos; i++) t += 1700 + _azar.nextInt(1400),
    ];
    _toques.clear();
    setState(() {
      _sonando = true;
      _aviso = '';
    });
    try {
      final carpeta = await getTemporaryDirectory();
      final archivo = File('${carpeta.path}/pitidos_$_ronda.wav')
        ..writeAsBytesSync(_wav(_tiempos));
      await _player.open(Media(archivo.path), play: false);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      _reloj
        ..reset()
        ..start();
      await _player.play();
      _fin = Timer(Duration(milliseconds: _tiempos.last + 1800), _terminar);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sonando = false;
        _aviso = 'No se pudo reproducir la prueba';
      });
    }
  }

  void _tocar() {
    if (!_sonando) return;
    final ahora = _reloj.elapsedMilliseconds;
    final i = _tiempos.lastIndexWhere((t) => t <= ahora);
    if (i == -1) return;
    final demora = ahora - _tiempos[i];
    // Muy rápido = adivinado; muy lento = distracción
    if (demora < 100 || demora > 1600) return;
    setState(() => _toques.putIfAbsent(i, () => demora));
  }

  void _terminar() {
    if (!mounted) return;
    _reloj.stop();
    _player.stop();
    setState(() {
      _sonando = false;
      if (_toques.length < _minimoToques) {
        _aviso = 'Muy pocos toques. Sube el volumen y repite esta ronda';
        return;
      }
      final orden = _toques.values.toList()..sort();
      final media = orden[orden.length ~/ 2];
      if (_ronda == 0) {
        _altavoz = media;
      } else {
        // Menos de 40 ms es ruido de la medición
        final retraso = media - _altavoz;
        r.cambiarRetrasoAudio(retraso < 40 ? 0 : retraso);
      }
      _ronda++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texto = switch (_ronda) {
      0 => 'Paso 1 de 2\n\nDesconecta los audífonos y sube el volumen. '
          'Sonará por el teléfono.',
      1 => 'Paso 2 de 2\n\nAhora conecta tus audífonos, póntelos '
          'y vuelve a hacerlo.',
      _ => r.retrasoAudio == 0
          ? 'Listo: tus audífonos no tienen un retraso que se note.'
          : 'Listo: tus audífonos se retrasan ${r.retrasoAudio} ms. '
              'La letra ya se ajustó.',
    };
    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorFondo,
        title: const Text('Audífonos'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(texto, style: TextStyle(color: colorTexto, fontSize: 17)),
              const SizedBox(height: 12),
              if (_ronda < 2)
                Text(
                  'Toca el botón solo cuando escuches cada pitido. No '
                  'intentes adivinar ni seguir un ritmo: suenan a destiempo '
                  'a propósito.',
                  style: TextStyle(color: colorTextoSuave, fontSize: 15),
                ),
              const SizedBox(height: 8),
              Text(_aviso, style: TextStyle(color: colorDurazno)),
              Expanded(
                child: Center(
                  child: _sonando
                      ? GestureDetector(
                          onTapDown: (_) => _tocar(),
                          child: Container(
                            width: 220,
                            height: 220,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colorDurazno,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '¡Lo escuché!\n${_toques.length}/$_pitidos',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colorFondo,
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        )
                      : _ronda < 2
                          ? FilledButton(
                              onPressed: _empezarRonda,
                              child: const Text('Empezar'),
                            )
                          : FilledButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Cerrar'),
                            ),
                ),
              ),
              if (!_sonando && r.retrasoAudio != 0)
                TextButton(
                  onPressed: () => setState(() => r.cambiarRetrasoAudio(0)),
                  child: Text('Quitar el ajuste (${r.retrasoAudio} ms)'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// Un archivo WAV en silencio con un pitido corto en cada momento (ms)
Uint8List _wav(List<int> tiempos) {
  final total = (tiempos.last + 2000) * _muestras ~/ 1000;
  final datos = ByteData(44 + total * 2);
  void texto(int en, String s) {
    for (var i = 0; i < s.length; i++) {
      datos.setUint8(en + i, s.codeUnitAt(i));
    }
  }

  texto(0, 'RIFF');
  datos.setUint32(4, 36 + total * 2, Endian.little);
  texto(8, 'WAVEfmt ');
  datos.setUint32(16, 16, Endian.little);
  datos.setUint16(20, 1, Endian.little); // PCM
  datos.setUint16(22, 1, Endian.little); // mono
  datos.setUint32(24, _muestras, Endian.little);
  datos.setUint32(28, _muestras * 2, Endian.little);
  datos.setUint16(32, 2, Endian.little);
  datos.setUint16(34, 16, Endian.little);
  texto(36, 'data');
  datos.setUint32(40, total * 2, Endian.little);
  for (final t in tiempos) {
    final inicio = t * _muestras ~/ 1000;
    for (var i = 0; i < _muestras ~/ 10; i++) {
      final v = (sin(2 * pi * 1000 * i / _muestras) * 20000).round();
      datos.setInt16(44 + (inicio + i) * 2, v, Endian.little);
    }
  }
  return datos.buffer.asUint8List();
}
