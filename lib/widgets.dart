import 'package:material_ui/material_ui.dart';

import 'main.dart';

// Botón circular reutilizable (los de los controles)
class BotonRedondo extends StatelessWidget {
  const BotonRedondo({
    super.key,
    required this.icono,
    required this.tamano,
    required this.onTap,
    this.color,
    this.fondo,
    this.tooltip,
  });

  final IconData icono;
  final double tamano;
  final VoidCallback? onTap; // null = desactivado
  final Color? color; // null = el de la paleta
  final Color? fondo;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final boton = Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: fondo ?? colorBoton,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: tamano,
            child: Icon(icono, color: color ?? colorTexto, size: tamano * 0.5),
          ),
        ),
      ),
    );
    return tooltip == null ? boton : Tooltip(message: tooltip!, child: boton);
  }
}

// Botón ovalado con texto (Opciones, Salir, Pegar...)
class BotonPildora extends StatelessWidget {
  const BotonPildora({
    super.key,
    required this.texto,
    required this.onTap,
    this.icono,
    this.color,
    this.fondo,
    this.compacto = false,
  });

  final String texto;
  final VoidCallback onTap;
  final IconData? icono;
  final Color? color; // null = el de la paleta
  final Color? fondo;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fondo ?? colorBoton,
      borderRadius: BorderRadius.circular(compacto ? 14 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compacto ? 12 : 16,
            vertical: compacto ? 6 : 10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icono != null) ...[
                Icon(icono, size: 18, color: color ?? colorTexto),
                const SizedBox(width: 6),
              ],
              Text(
                texto,
                style: TextStyle(
                  color: color ?? colorTexto,
                  fontSize: compacto ? 13 : 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Cuadrito de 2x2 portadas (o una sola si hay menos de 4 canciones)
class Mosaico extends StatelessWidget {
  const Mosaico({super.key, required this.canciones, this.tamano = 56});

  final List<Cancion> canciones;
  final double tamano;

  Widget _imagen(Cancion? c, double lado, int cache) {
    if (c?.portada != null) {
      return Image.memory(
        c!.portada!,
        width: lado,
        height: lado,
        fit: BoxFit.cover,
        cacheWidth: cache,
        gaplessPlayback: true,
      );
    }
    return Container(
      width: lado,
      height: lado,
      color: colorMarco,
      child: c == null
          ? null
          : Icon(Icons.music_note, size: lado * 0.45, color: colorTextoSuave),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mitad = tamano / 2;
    final Widget contenido;
    if (canciones.length < 4) {
      contenido =
          _imagen(canciones.isEmpty ? null : canciones.first, tamano, 128);
    } else {
      contenido = Column(
        children: [
          Row(children: [
            _imagen(canciones[0], mitad, 64),
            _imagen(canciones[1], mitad, 64),
          ]),
          Row(children: [
            _imagen(canciones[2], mitad, 64),
            _imagen(canciones[3], mitad, 64),
          ]),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(dimension: tamano, child: contenido),
    );
  }
}

// Fila grande y redondeada del menú
class TarjetaLista extends StatelessWidget {
  const TarjetaLista({
    super.key,
    required this.titulo,
    required this.subtitulo,
    required this.mosaico,
    required this.onTap,
    this.onLongPress,
    this.activa = false,
    this.acciones = const [],
  });

  final String titulo;
  final String subtitulo;
  final List<Cancion> mosaico;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool activa; // borde durazno = es la lista que está sonando
  final List<Widget> acciones;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colorBoton,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: activa
              ? BorderSide(color: colorDurazno, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Mosaico(canciones: mosaico),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: colorTexto,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, color: colorTextoSuave),
                      ),
                    ],
                  ),
                ),
                ...acciones,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Portada pequeñita para la lista
class Miniatura extends StatelessWidget {
  const Miniatura({super.key, required this.cancion});

  final Cancion cancion;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox.square(
        dimension: 48,
        child: cancion.portada != null
            ? Image.memory(
                cancion.portada!,
                fit: BoxFit.cover,
                cacheWidth: 96,
                gaplessPlayback: true,
              )
            : Container(
                color: colorBoton,
                child: Icon(Icons.music_note, color: colorTextoSuave),
              ),
      ),
    );
  }
}

// Pregunta de sí o no. false = cancelar (o cerrar tocando fuera)
Future<bool> preguntar(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String si,
  Color? colorSi,
}) async {
  final respuesta = await showDialog<bool>(
    context: context,
    builder: (dialogo) => AlertDialog(
      backgroundColor: colorBoton,
      title: Text(titulo, style: TextStyle(color: colorTexto)),
      content: SingleChildScrollView(
        child: Text(texto, style: TextStyle(color: colorTextoSuave)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogo, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogo, true),
          child: Text(si, style: TextStyle(color: colorSi ?? colorAcento)),
        ),
      ],
    ),
  );
  return respuesta == true;
}

Future<bool> confirmarBorrarPlaylist(BuildContext context, Playlist p) =>
    preguntar(context,
        titulo: '¿Borrar "${p.nombre}"?',
        texto: 'Las canciones no se borran.',
        si: 'Borrar',
        colorSi: colorFavorito);
