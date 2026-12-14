import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'pantalla_lista.dart';

// Lista de artistas; al tocar uno se ven sus canciones
class PantallaArtistas extends StatelessWidget {
  const PantallaArtistas({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final artistas = r.artistas;
        final nombres = artistas.keys.toList();
        return Scaffold(
          appBar: AppBar(
            backgroundColor: colorFondo,
            title: Text('Artistas (${nombres.length})'),
          ),
          body: nombres.isEmpty
              ? const Center(
                  child: Text(
                    'Agrega canciones para ver tus artistas',
                    style: TextStyle(color: colorTextoSuave),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: nombres.length,
                  itemBuilder: (context, i) {
                    final nombre = nombres[i];
                    final canciones = artistas[nombre]!;
                    return TarjetaLista(
                      titulo: nombre,
                      subtitulo: textoCanciones(canciones.length),
                      mosaico: canciones,
                      activa: r.listaActivaId == 'artista:$nombre',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PantallaLista(
                            reproductor: r,
                            id: 'artista:$nombre',
                            titulo: nombre,
                            obtener: () => r.artistas[nombre] ?? const [],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
