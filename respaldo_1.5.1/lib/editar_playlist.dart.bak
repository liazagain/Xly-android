import 'package:material_ui/material_ui.dart';

import 'busqueda.dart' show normalizar;
import 'main.dart';

// =============================================================
//  CREAR / EDITAR PLAYLIST (nombre, descripción y qué canciones tiene)
//  Aquí se AGREGAN canciones. Para quitarlas o cambiarlas de lugar se usa
//  el "Modo edición" de la propia playlist.
// =============================================================
class PantallaEditarPlaylist extends StatefulWidget {
  const PantallaEditarPlaylist({
    super.key,
    required this.reproductor,
    this.playlist, // null = crear una nueva
  });

  final Reproductor reproductor;
  final Playlist? playlist;

  @override
  State<PantallaEditarPlaylist> createState() => _PantallaEditarPlaylistState();
}

class _PantallaEditarPlaylistState extends State<PantallaEditarPlaylist> {
  late final TextEditingController nombre =
      TextEditingController(text: widget.playlist?.nombre ?? '');
  late final TextEditingController descripcion =
      TextEditingController(text: widget.playlist?.descripcion ?? '');
  late final Set<String> seleccion =
      <String>{...?widget.playlist?.rutas}; // rutas marcadas
  String filtro = '';

  @override
  void dispose() {
    nombre.dispose();
    descripcion.dispose();
    super.dispose();
  }

  InputDecoration decoracion(String etiqueta, {Widget? icono}) {
    return InputDecoration(
      hintText: etiqueta,
      hintStyle: const TextStyle(color: colorTextoSuave),
      prefixIcon: icono,
      filled: true,
      fillColor: colorBoton,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: colorDurazno, width: 2),
      ),
    );
  }

  void guardar() {
    final nombreFinal = nombre.text.trim();
    if (nombreFinal.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ponle un nombre a la playlist')),
      );
      return;
    }
    // Las que ya estaban conservan su orden; las nuevas van al final
    final previas = widget.playlist?.rutas ?? <String>[];
    final orden = [
      ...previas.where(seleccion.contains),
      ...seleccion.where((ruta) => !previas.contains(ruta)),
    ];
    widget.reproductor.guardarPlaylist(Playlist(
      id: widget.playlist?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      nombre: nombreFinal,
      descripcion: descripcion.text.trim(),
      rutas: orden,
    ));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.reproductor;
    final biblioteca = r.biblioteca;
    final texto = normalizar(filtro);
    final visibles = texto.isEmpty
        ? biblioteca
        : biblioteca
            .where((c) =>
                normalizar('${c.titulo} ${c.artista} ${c.album}').contains(texto))
            .toList();
    // La portada de la playlist es el mosaico de sus canciones
    final paraMosaico = [
      for (final c in biblioteca)
        if (seleccion.contains(c.ruta)) c,
    ];

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Volver',
                        icon: const Icon(Icons.arrow_back_ios_new,
                            color: colorTexto),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Text(
                        widget.playlist == null ? 'NUEVA LISTA' : 'EDITAR LISTA',
                        style: estiloTitulo.copyWith(fontSize: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: nombre,
                    style: const TextStyle(color: colorTexto),
                    decoration: decoracion('Nombre'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descripcion,
                    style: const TextStyle(color: colorTexto),
                    decoration: decoracion('Descripción (opcional)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    style: const TextStyle(color: colorTexto),
                    decoration: decoracion(
                      'Buscar canciones...',
                      icono: const Icon(Icons.search, color: colorTextoSuave),
                    ),
                    onChanged: (v) => setState(() => filtro = v),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Mosaico(canciones: paraMosaico, tamano: 40),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Portada: mosaico con las canciones de la lista',
                          style: TextStyle(color: colorTextoSuave, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      BotonPildora(
                        texto: 'Todas',
                        onTap: () => setState(
                            () => seleccion.addAll(visibles.map((c) => c.ruta))),
                      ),
                      const SizedBox(width: 8),
                      BotonPildora(
                        texto: 'Ninguna',
                        onTap: () => setState(() =>
                            seleccion.removeAll(visibles.map((c) => c.ruta))),
                      ),
                      const Spacer(),
                      Text(
                        seleccion.length == 1
                            ? '1 elegida'
                            : '${seleccion.length} elegidas',
                        style:
                            const TextStyle(color: colorDurazno, fontSize: 15),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: biblioteca.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'Primero agrega canciones a la biblioteca para poder elegirlas',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: colorTextoSuave),
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: visibles.length,
                            itemBuilder: (context, i) {
                              final c = visibles[i];
                              return CheckboxListTile(
                                value: seleccion.contains(c.ruta),
                                activeColor: colorDurazno,
                                checkColor: colorFondo,
                                secondary: Miniatura(cancion: c),
                                title: Text(
                                  c.titulo,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: colorTexto),
                                ),
                                subtitle: Text(
                                  c.artista,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: colorTextoSuave),
                                ),
                                onChanged: (v) => setState(() {
                                  if (v == true) {
                                    seleccion.add(c.ruta);
                                  } else {
                                    seleccion.remove(c.ruta);
                                  }
                                }),
                              );
                            },
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: colorBoton,
                                foregroundColor: colorTexto,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text(
                                'Cancelar',
                                style: TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: colorDurazno,
                                foregroundColor: colorFondo,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: guardar,
                              child: const Text(
                                'Guardar',
                                style: TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
