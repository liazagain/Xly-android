import 'package:material_ui/material_ui.dart';

import 'descargas.dart';
import 'editar_playlist.dart';
import 'main.dart';
import 'orden.dart';
import 'pantalla_lista.dart';

// =============================================================
//  MENÚ DE LA BIBLIOTECA (se abre con el botón ☰)
//  Arriba las listas fijas; abajo las playlists del usuario, que se
//  pueden ordenar a mano ("Ordenar" + mantener pulsada y arrastrar) o
//  con el botón de orden (Personalizado, Por lista, Recientes, Antiguas).
// =============================================================
class PantallaMenu extends StatefulWidget {
  const PantallaMenu({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaMenu> createState() => _PantallaMenuState();
}

class _PantallaMenuState extends State<PantallaMenu> {
  bool _ordenando = false; // arrastrando playlists para cambiar su orden

  Reproductor get r => widget.reproductor;

  void _abrir(BuildContext context, Widget pantalla) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => pantalla));
  }

  Future<void> _confirmarBorrar(BuildContext context, Playlist p) async {
    final borrar = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('¿Borrar "${p.nombre}"?',
            style: const TextStyle(color: colorTexto)),
        content: const Text(
          'Las canciones no se borran, solo la playlist.',
          style: TextStyle(color: colorTextoSuave),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: const Text('Borrar', style: TextStyle(color: colorFavorito)),
          ),
        ],
      ),
    );
    if (borrar == true) r.borrarPlaylist(p);
  }

  Widget _tarjetaPlaylist(BuildContext context, Playlist p,
      {required bool ordenando}) {
    final canciones = r.cancionesDe(p);
    return TarjetaLista(
      titulo: p.nombre,
      subtitulo: p.descripcion.isEmpty
          ? textoCanciones(canciones.length)
          : '${textoCanciones(canciones.length)} · ${p.descripcion}',
      mosaico: canciones,
      activa: r.listaActivaId == 'playlist:${p.id}',
      acciones: ordenando
          ? const [
              Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.drag_handle, color: colorTextoSuave),
              ),
            ]
          : [
              BotonPildora(
                texto: 'editar',
                compacto: true,
                fondo: colorFondo,
                onTap: () => _abrir(
                  context,
                  PantallaEditarPlaylist(reproductor: r, playlist: p),
                ),
              ),
              const SizedBox(width: 6),
              BotonPildora(
                texto: 'borrar',
                compacto: true,
                fondo: colorFondo,
                color: colorFavorito,
                onTap: () => _confirmarBorrar(context, p),
              ),
            ],
      onTap: ordenando
          ? () {}
          : () => _abrir(
                context,
                PantallaLista(
                  reproductor: r,
                  id: 'playlist:${p.id}',
                  titulo: p.nombre,
                  playlistId: p.id,
                  mensajeVacio:
                      'Playlist vacía. Usa "Editar playlist" para agregar canciones',
                ),
              ),
    );
  }

  // El título "TUS LISTAS" con el botón de orden y el de "Ordenar"
  Widget _encabezadoListas(Orden orden, bool ordenando) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
      child: Row(
        children: [
          Text('TUS LISTAS', style: estiloTitulo.copyWith(fontSize: 12)),
          const Spacer(),
          BotonPildora(
            texto: orden.etiqueta,
            compacto: true,
            onTap: () {
              setState(() => _ordenando = false);
              r.cambiarOrden('menu', siguienteOrden(orden, ordenesDelMenu));
            },
          ),
          if (orden == Orden.personalizado && r.playlists.length > 1) ...[
            const SizedBox(width: 6),
            BotonPildora(
              texto: ordenando ? 'Listo' : 'Ordenar',
              compacto: true,
              color: ordenando ? colorFondo : colorTexto,
              fondo: ordenando ? colorDurazno : colorBoton,
              onTap: () => setState(() => _ordenando = !_ordenando),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final artistas = r.artistas;
        final favoritas = r.favoritasLista;
        final masEscuchadas = r.masEscuchadas;
        final orden = r.ordenDe('menu', Orden.personalizado, ordenesDelMenu);
        final ordenando = _ordenando && orden == Orden.personalizado;
        final listas = ordenar<Playlist>(
          r.playlists,
          orden,
          titulo: (p) => p.nombre,
          fecha: (p) => p.creada,
        );
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Column(
                    children: [
                      // <  MENU            Config  Salir
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Volver',
                            icon: const Icon(Icons.arrow_back_ios_new,
                                color: colorTexto),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Text(
                            'MENU',
                            style: estiloTitulo.copyWith(fontSize: 16),
                          ),
                          const Spacer(),
                          BotonPildora(
                            texto: 'Config',
                            icono: Icons.settings,
                            onTap: () => showModalBottomSheet(
                              context: context,
                              backgroundColor: colorFondo,
                              builder: (_) => PanelOpciones(reproductor: r),
                            ),
                          ),
                          const SizedBox(width: 8),
                          BotonPildora(
                            texto: 'Salir',
                            color: colorFavorito,
                            onTap: () => salirDeVerdad(r),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView(
                          children: [
                            TarjetaLista(
                              titulo: 'Toda la biblioteca',
                              subtitulo: r.leyendoArchivos
                                  ? (r.avanceAgregar.isEmpty
                                      ? 'Leyendo canciones...'
                                      : r.avanceAgregar)
                                  : textoCanciones(r.biblioteca.length),
                              mosaico: r.biblioteca,
                              activa: r.listaActivaId == 'biblioteca',
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'biblioteca',
                                  titulo: 'Toda la biblioteca',
                                  obtener: () => r.biblioteca,
                                  agregar: true,
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Favoritas',
                              subtitulo: textoCanciones(favoritas.length),
                              mosaico: favoritas,
                              activa: r.listaActivaId == 'favoritas',
                              acciones: const [
                                Padding(
                                  padding: EdgeInsets.only(right: 8),
                                  child:
                                      Icon(Icons.favorite, color: colorFavorito),
                                ),
                              ],
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'favoritas',
                                  titulo: 'Favoritas',
                                  obtener: () => r.favoritasLista,
                                  mensajeVacio:
                                      'Toca el corazón en el reproductor para guardar canciones aquí',
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Más escuchadas',
                              subtitulo: textoCanciones(masEscuchadas.length),
                              mosaico: masEscuchadas,
                              activa: r.listaActivaId == 'masescuchadas',
                              onTap: () => _abrir(
                                context,
                                PantallaLista(
                                  reproductor: r,
                                  id: 'masescuchadas',
                                  titulo: 'Más escuchadas',
                                  obtener: () => r.masEscuchadas,
                                  permiteOrden: false,
                                  mensajeVacio:
                                      'Aquí aparecerán las canciones que más reproduzcas',
                                ),
                              ),
                            ),
                            TarjetaLista(
                              titulo: 'Artistas',
                              subtitulo:
                                  '${artistas.length} artistas · ${r.totalAlbumes} álbumes',
                              mosaico: [
                                for (final lista in artistas.values) lista.first,
                              ].take(4).toList(),
                              activa: (r.listaActivaId ?? '')
                                  .startsWith('artista:'),
                              onTap: () => _abrir(
                                context,
                                PantallaArtistas(reproductor: r),
                              ),
                            ),
                            if (listas.isNotEmpty)
                              _encabezadoListas(orden, ordenando),
                            if (ordenando)
                              // Mantén pulsada una lista y arrástrala
                              ReorderableListView(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                buildDefaultDragHandles: false,
                                onReorder: (viejo, nuevo) {
                                  if (nuevo > viejo) nuevo--;
                                  r.moverPlaylist(viejo, nuevo);
                                },
                                children: [
                                  for (var i = 0; i < listas.length; i++)
                                    ReorderableDelayedDragStartListener(
                                      key: ValueKey(listas[i].id),
                                      index: i,
                                      child: _tarjetaPlaylist(context, listas[i],
                                          ordenando: true),
                                    ),
                                ],
                              )
                            else
                              for (final p in listas)
                                _tarjetaPlaylist(context, p, ordenando: false),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 52,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: colorDurazno,
                                  foregroundColor: colorFondo,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                onPressed: () => _abrir(
                                  context,
                                  PantallaEditarPlaylist(reproductor: r),
                                ),
                                child: const Text(
                                  '+ Nueva playlist',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 1,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: colorBoton,
                                  foregroundColor: colorAcento,
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                onPressed: () => _abrir(
                                  context,
                                  PantallaDescargar(reproductor: r),
                                ),
                                child: const Text(
                                  'Descargar',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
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
      },
    );
  }
}
