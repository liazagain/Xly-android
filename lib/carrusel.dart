import 'package:material_ui/material_ui.dart';

import 'main.dart';

// =============================================================
//  CARRUSEL DE PORTADAS: la anterior y la siguiente se asoman a
//  los lados y siguen al dedo junto con la actual
// =============================================================
const _separacion = 12.0;

// Lo que hay que mover el dedo para pasar de una portada a otra
double pasoCarrusel(double ancho, double alto) =>
    _lado(ancho, alto) + _separacion;

double _lado(double ancho, double alto) =>
    [alto, 260.0, ancho * 0.74].reduce((a, b) => a < b ? a : b);

class Carrusel extends StatelessWidget {
  const Carrusel({
    super.key,
    required this.reproductor,
    required this.desplazamiento,
    required this.alMedir,
    required this.alDobleToque,
  });

  final Reproductor reproductor;
  final Animation<double> desplazamiento; // píxeles que se ha deslizado
  final void Function(double paso) alMedir;
  final VoidCallback alDobleToque;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return LayoutBuilder(
      builder: (context, limites) {
        final ancho = limites.maxWidth;
        final lado = _lado(ancho, limites.maxHeight);
        final paso = lado + _separacion;
        alMedir(paso);
        final centro = (ancho - lado) / 2;
        return GestureDetector(
          onDoubleTap: alDobleToque,
          child: ClipRect(
            child: Container(
              width: ancho,
              height: lado,
              color: colorMarco,
              child: AnimatedBuilder(
                animation: desplazamiento,
                builder: (context, _) => Stack(
                  children: [
                    for (final i in const [-1, 0, 1])
                      if (i == 0 || r.vecina(i) != null)
                        Positioned(
                          left: centro + i * paso + desplazamiento.value,
                          top: 0,
                          width: lado,
                          height: lado,
                          child: _portada(
                            i == 0 ? r.cancionActual : r.vecina(i),
                            lado,
                            // La que llega al centro se va aclarando
                            1 -
                                0.5 *
                                    ((i * paso + desplazamiento.value).abs() /
                                            paso)
                                        .clamp(0.0, 1.0),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _portada(Cancion? cancion, double lado, double opacidad) {
    return Opacity(
      opacity: opacidad,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: cancion?.portada != null
            ? Image.memory(
                cancion!.portada!,
                fit: BoxFit.cover,
                cacheWidth: 600, // la reduce para no gastar memoria
                gaplessPlayback: true, // sin parpadeo al cambiar
              )
            : Container(
                color: colorBoton,
                child: Icon(
                  Icons.music_note,
                  size: lado * 0.4,
                  color: colorTextoSuave,
                ),
              ),
      ),
    );
  }
}
