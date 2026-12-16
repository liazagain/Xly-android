import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'paleta.dart';
import 'reproductor.dart';

// =============================================================
//  COLORES Y FUENTE
//  Los colores salen de la paleta actual: la de siempre (café) o la
//  de la portada de la canción que suena. Cambia los originales en
//  paleta.dart.
// =============================================================
final paletaActual = ValueNotifier<Paleta>(paletaOriginal);

Color get colorFondo => Color(paletaActual.value.fondo); // fondo
Color get colorBoton =>
    Color(paletaActual.value.boton); // círculos de los botones
Color get colorMarco =>
    Color(paletaActual.value.marco); // franja detrás de la portada
Color get colorAcento =>
    Color(paletaActual.value.acento); // barra de progreso, letras
Color get colorDurazno =>
    Color(paletaActual.value.durazno); // play y modos activos
Color get colorTexto => Color(paletaActual.value.texto);
Color get colorTextoSuave => Color(paletaActual.value.textoSuave);
const colorFavorito = Color(0xFFFF7A93); // rosado del corazón y "Salir"
const fuente = 'VT323'; // texto normal
const fuenteTitulo = 'PressStart2P'; // títulos
const fuenteRespaldo = 'FusionPixel'; // japonés, chino, coreano...
const escalaTexto = 1.2; // VT323 se ve pequeña, se agranda un poco

// Estilo para títulos (PressStart2P es muy ancha: usa tamaños chicos)
TextStyle get estiloTitulo => TextStyle(
  fontFamily: fuenteTitulo,
  fontFamilyFallback: const [fuenteRespaldo],
  color: colorTexto,
);

// Mira qué canción suena y lleva la app a los colores de su portada
class ColoresDePortada {
  ColoresDePortada(this.reproductor) {
    reproductor.addListener(_revisar);
    _revisar();
  }

  final Reproductor reproductor;
  Uint8List? _portada;
  bool _activo = false;
  Timer? _transicion;
  int _turno = 0;

  void _revisar() {
    final activo = reproductor.coloresDePortada;
    final portada = activo ? reproductor.cancionActual?.portada : null;
    if (identical(portada, _portada) && activo == _activo) return;
    _portada = portada;
    _activo = activo;
    unawaited(_cambiar(portada));
  }

  Future<void> _cambiar(Uint8List? portada) async {
    final turno = ++_turno;
    var nueva = paletaOriginal;
    if (portada != null) {
      try {
        // Con 40x40 píxeles sobra para saber de qué color es
        final codec = await ui.instantiateImageCodec(
          portada,
          targetWidth: 40,
          targetHeight: 40,
        );
        final cuadro = await codec.getNextFrame();
        final datos = await cuadro.image.toByteData();
        cuadro.image.dispose();
        codec.dispose();
        if (datos != null) {
          nueva = paletaDePixeles(datos.buffer.asUint8List());
        }
      } catch (_) {
        // Imagen rara: se quedan los colores de siempre
      }
    }
    if (turno != _turno) return; // ya cambió de canción otra vez
    _transicion?.cancel();
    final desde = paletaActual.value;
    if (desde.igual(nueva)) return;
    const pasos = 10;
    var paso = 0;
    _transicion = Timer.periodic(const Duration(milliseconds: 35), (reloj) {
      paso++;
      paletaActual.value = desde.hacia(nueva, paso / pasos);
      if (paso >= pasos) reloj.cancel();
    });
  }
}
