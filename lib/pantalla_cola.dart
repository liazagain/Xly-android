import 'package:material_ui/material_ui.dart';

import 'main.dart';

// =============================================================
//  A CONTINUACIÓN: lo que suena y lo que viene después.
//  Tocar = saltar ahí, X = quitar, mantener pulsada = mover
// =============================================================
class PantallaCola extends StatelessWidget {
  const PantallaCola({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final primera = r.actual == null ? 0 : r.actual! + 1;
        final siguientes = r.cola.sublist(primera);
        final sonando = r.cancionActual;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: colorFondo,
            title: const Text('A continuación'),
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (sonando != null)
                  ListTile(
                    leading: Miniatura(cancion: sonando),
                    title: _linea(sonando.titulo, colorAcento, 17),
                    subtitle: _linea(sonando.artista, colorTextoSuave, 13),
                    trailing: Icon(Icons.graphic_eq, color: colorAcento),
                  ),
                Divider(color: colorBoton),
                Expanded(
                  child: siguientes.isEmpty
                      ? Center(
                          child: Text(
                            'No hay nada más en la cola',
                            style: TextStyle(color: colorTextoSuave),
                          ),
                        )
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          itemCount: siguientes.length,
                          onReorderItem: (de, a) =>
                              r.moverEnCola(primera + de, primera + a),
                          itemBuilder: (context, i) {
                            final c = siguientes[i];
                            return ReorderableDelayedDragStartListener(
                              key: ValueKey(c.ruta),
                              index: i,
                              child: ListTile(
                                leading: Miniatura(cancion: c),
                                title: _linea(c.titulo, colorTexto, 16),
                                subtitle:
                                    _linea(c.artista, colorTextoSuave, 13),
                                trailing: IconButton(
                                  tooltip: 'Quitar de la cola',
                                  icon: Icon(Icons.close,
                                      color: colorTextoSuave),
                                  onPressed: () => r.quitarDeCola(c.ruta),
                                ),
                                onTap: () => r.reproducir(primera + i),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _linea(String texto, Color color, double tamano) => Text(
        texto,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: tamano),
      );
}
