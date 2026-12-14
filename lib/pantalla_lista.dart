import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'busqueda.dart' show normalizar;
import 'editar_playlist.dart';
import 'elegir_musica.dart';
import 'main.dart';
import 'orden.dart';

// =============================================================
//  LISTA DE CANCIONES (la usan biblioteca, favoritas, playlists...)
//   - Buscador y botón de orden que va rotando entre criterios
//   - "Elegir": marca varias canciones para actuar sobre todas a la vez
//   - Solo en playlists: "Editar playlist" (agregar canciones) y
//     "Modo edición" (quitar con la X y reordenar arrastrando)
// =============================================================
class PantallaLista extends StatefulWidget {
  const PantallaLista({
    super.key,
    required this.reproductor,
    required this.id,
    required this.titulo,
    this.obtener, // las canciones de la lista (no hace falta en playlists)
    this.playlistId, // si es una playlist del usuario
    this.agregar = false, // muestra el botón + para agregar archivos
    this.permiteOrden = true, // false = el orden es fijo (ej. más escuchadas)
    this.mensajeVacio = 'No hay canciones todavía',
  });

  final Reproductor reproductor;
  final String id; // identifica la lista (para resaltarla y recordar su orden)
  final String titulo;
  final List<Cancion> Function()? obtener;
  final String? playlistId;
  final bool agregar;
  final bool permiteOrden;
  final String mensajeVacio;

  @override
  State<PantallaLista> createState() => _PantallaListaState();
}

class _PantallaListaState extends State<PantallaLista> {
  final _busqueda = TextEditingController();
  String _filtro = '';
  bool _eligiendo = false;
  bool _editando = false;
  final Set<String> _marcadas = {}; // rutas elegidas

  Reproductor get r => widget.reproductor;

  // La playlist se busca por id cada vez, porque al guardarla desde
  // "Editar playlist" se reemplaza por una copia nueva
  Playlist? get _playlist {
    final id = widget.playlistId;
    if (id == null) return null;
    return r.playlists.where((p) => p.id == id).firstOrNull;
  }

  bool get _esBiblioteca => widget.id == 'biblioteca';
  bool get _esPlaylist => widget.playlistId != null;

  List<Orden> get _criterios => _esPlaylist ? ordenesPlaylist : ordenesCanciones;

  // El orden que eligió la persona para esta lista (se recuerda)
  Orden get _ordenElegido => r.ordenDe(
        widget.id,
        _esPlaylist ? Orden.personalizado : Orden.antiguas,
        _criterios,
      );

  // En modo edición siempre se ve el orden personalizado (el que se puede mover)
  Orden get _ordenActivo {
    if (_editando) return Orden.personalizado;
    return widget.permiteOrden ? _ordenElegido : Orden.personalizado;
  }

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  // ---------- qué canciones se muestran ----------

  List<Cancion> _todas() {
    final p = _playlist;
    if (_esPlaylist) return p == null ? const [] : r.cancionesDe(p);
    return widget.obtener?.call() ?? const [];
  }

  List<Cancion> _visibles() {
    var lista = _todas();
    final texto = normalizar(_filtro);
    if (texto.isNotEmpty) {
      lista = lista
          .where((c) =>
              normalizar('${c.titulo} ${c.artista} ${c.album}').contains(texto))
          .toList();
    }
    return r.ordenarCanciones(lista, _ordenActivo);
  }

  // ---------- acciones ----------

  void _siguienteOrden() {
    r.cambiarOrden(widget.id, siguienteOrden(_ordenElegido, _criterios));
  }

  void _irAlReproductor() {
    Navigator.of(context).popUntil((ruta) => ruta.isFirst);
  }

  void _reproducir(List<Cancion> lista, int indice) {
    if (lista.isEmpty) return;
    // Esta lista (en el orden que se ve) pasa a ser la cola
    r.reproducirLista(widget.id, lista, indice);
    _irAlReproductor();
  }

  void _aleatorio(List<Cancion> lista) {
    if (lista.isEmpty) return;
    if (!r.aleatorio) r.cambiarAleatorio();
    _reproducir(lista, Random().nextInt(lista.length));
  }

  void _alternarMarca(Cancion c) {
    setState(() {
      if (!_marcadas.add(c.ruta)) _marcadas.remove(c.ruta);
    });
  }

  void _salirDeElegir() {
    setState(() {
      _eligiendo = false;
      _marcadas.clear();
    });
  }

  void _mensaje(String texto) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  Future<bool> _confirmar(String titulo, String detalle, String boton) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text(titulo, style: const TextStyle(color: colorTexto)),
        content: Text(detalle, style: const TextStyle(color: colorTextoSuave)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: Text(boton, style: const TextStyle(color: colorFavorito)),
          ),
        ],
      ),
    );
    return si == true;
  }

  Future<void> _borrarDeBiblioteca(List<Cancion> canciones) async {
    if (canciones.isEmpty) return;
    final uno = canciones.length == 1;
    final si = await _confirmar(
      uno ? '¿Borrar "${canciones.first.titulo}"?' : '¿Borrar ${canciones.length} canciones?',
      'Se borran de la biblioteca, de las playlists y de favoritas, junto con '
          'la copia que guardó Xly. Tu archivo original no se toca.',
      'Borrar',
    );
    if (!si || !mounted) return;
    await r.quitarVariasDeBiblioteca(canciones);
    if (mounted) _salirDeElegir();
  }

  Future<String?> _pedirNombre() {
    final controlador = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: const Text('Nueva playlist', style: TextStyle(color: colorTexto)),
        content: TextField(
          controller: controlador,
          autofocus: true,
          style: const TextStyle(color: colorTexto),
          decoration: const InputDecoration(hintText: 'Nombre'),
          onSubmitted: (v) => Navigator.pop(dialogo, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, controlador.text.trim()),
            child: const Text('Crear', style: TextStyle(color: colorAcento)),
          ),
        ],
      ),
    );
  }

  // Las elegidas, en el orden en que se ven
  List<String> _rutasElegidas() => [
        for (final c in r.ordenarCanciones(_todas(), _ordenActivo))
          if (_marcadas.contains(c.ruta)) c.ruta,
      ];

  Future<void> _agregarAPlaylist() async {
    final rutas = _rutasElegidas();
    if (rutas.isEmpty) return;
    final destinos = r.playlists.where((p) => p.id != widget.playlistId).toList();
    final elegido = await showModalBottomSheet<Object>(
      context: context,
      backgroundColor: colorFondo,
      builder: (hoja) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                'Agregar ${textoCanciones(rutas.length)} a...',
                style: estiloTitulo.copyWith(fontSize: 14),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.add, color: colorAcento),
              title: const Text('Nueva playlist',
                  style: TextStyle(color: colorAcento)),
              onTap: () => Navigator.pop(hoja, 'nueva'),
            ),
            for (final p in destinos)
              ListTile(
                leading: const Icon(Icons.queue_music, color: colorTextoSuave),
                title: Text(p.nombre,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: colorTexto)),
                onTap: () => Navigator.pop(hoja, p),
              ),
          ],
        ),
      ),
    );
    if (!mounted || elegido == null) return;

    Playlist destino;
    if (elegido is Playlist) {
      destino = elegido;
    } else {
      final nombre = await _pedirNombre();
      if (!mounted || nombre == null || nombre.isEmpty) return;
      destino = Playlist(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        nombre: nombre,
      );
      r.guardarPlaylist(destino);
    }
    final agregadas = r.agregarAPlaylist(destino, rutas);
    _mensaje(agregadas == rutas.length
        ? 'Agregadas a "${destino.nombre}": $agregadas'
        : 'Agregadas a "${destino.nombre}": $agregadas '
            '(${rutas.length - agregadas} ya estaban)');
    _salirDeElegir();
  }

  Future<void> _editarPlaylist() async {
    final p = _playlist;
    if (p == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PantallaEditarPlaylist(reproductor: r, playlist: p),
    ));
  }

  // ---------- piezas de la pantalla ----------

  InputDecoration _decoracionBusqueda() {
    return InputDecoration(
      filled: true,
      fillColor: colorBoton,
      isDense: true,
      hintText: 'Buscar...',
      hintStyle: const TextStyle(color: colorTextoSuave),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      suffixIcon: _filtro.isEmpty
          ? null
          : IconButton(
              tooltip: 'Borrar búsqueda',
              icon: const Icon(Icons.clear, color: colorTextoSuave, size: 18),
              onPressed: () {
                _busqueda.clear();
                setState(() => _filtro = '');
              },
            ),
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

  Widget _botonGrande(IconData icono, String texto, VoidCallback? onTap,
      {bool activo = false, bool principal = false, Color? colorTextoBoton}) {
    final fondo = principal || activo ? colorDurazno : colorBoton;
    final color = principal || activo ? colorFondo : (colorTextoBoton ?? colorTexto);
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: fondo,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icono, size: 20, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    texto,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cabecera(int total, bool enSonido) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Volver',
          icon: const Icon(Icons.arrow_back_ios_new, color: colorTexto),
          onPressed: () => Navigator.of(context).pop(),
        ),
        Expanded(
          child: Text(
            widget.titulo,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: estiloTitulo.copyWith(fontSize: 16),
          ),
        ),
        if (enSonido && r.sonando)
          const Padding(
            padding: EdgeInsets.only(right: 6),
            child: Icon(Icons.graphic_eq, color: colorAcento, size: 20),
          ),
        Text(
          textoCanciones(total),
          style: const TextStyle(color: colorTextoSuave, fontSize: 13),
        ),
        if (widget.agregar) ...[
          const SizedBox(width: 8),
          r.leyendoArchivos
              ? const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: colorAcento),
                  ),
                )
              : BotonRedondo(
                  icono: Icons.add,
                  tamano: 36,
                  color: colorAcento,
                  tooltip: 'Agregar canciones',
                  onTap: () => mostrarAgregar(context, r),
                ),
        ],
      ],
    );
  }

  Widget _filaBuscar() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _busqueda,
            style: const TextStyle(color: colorTexto),
            decoration: _decoracionBusqueda(),
            onChanged: (v) => setState(() => _filtro = v),
          ),
        ),
        if (widget.permiteOrden) ...[
          const SizedBox(width: 8),
          BotonPildora(
            texto: _ordenActivo.etiqueta,
            color: _editando ? colorTextoSuave : colorTexto,
            onTap: _editando ? () {} : _siguienteOrden,
          ),
        ],
      ],
    );
  }

  Widget _filaElegir(List<Cancion> visibles) {
    return Row(
      children: [
        BotonPildora(
          texto: 'Todas',
          onTap: () => setState(() => _marcadas.addAll(visibles.map((c) => c.ruta))),
        ),
        const SizedBox(width: 8),
        BotonPildora(
          texto: 'Ninguna',
          onTap: () => setState(() => _marcadas.removeAll(visibles.map((c) => c.ruta))),
        ),
        const Spacer(),
        Text(
          _marcadas.length == 1 ? '1 elegida' : '${_marcadas.length} elegidas',
          style: const TextStyle(color: colorDurazno, fontSize: 15),
        ),
      ],
    );
  }

  Widget _filaCancion(List<Cancion> lista, int i, Playlist? playlist) {
    final c = lista[i];
    final sonando = c.ruta == r.cancionActual?.ruta;
    final marcada = _marcadas.contains(c.ruta);
    final fecha = fechaCorta(r.fechaDe(c));
    final detalle = [c.artista, if (fecha.isNotEmpty) 'Añadida el $fecha'].join(' · ');

    final Widget? derecha;
    if (_editando && playlist != null) {
      derecha = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BotonRedondo(
            icono: Icons.close,
            tamano: 34,
            fondo: colorFondo,
            tooltip: 'Quitar de la playlist',
            onTap: () => r.quitarDePlaylist(playlist, c),
          ),
          const Padding(
            padding: EdgeInsets.only(left: 6),
            child: Icon(Icons.drag_handle, color: colorTextoSuave),
          ),
        ],
      );
    } else if (_eligiendo) {
      derecha = null;
    } else {
      derecha = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.letra.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.lyrics_outlined, size: 18, color: colorTextoSuave),
            ),
          if (sonando && r.sonando)
            const Icon(Icons.graphic_eq, color: colorAcento),
          if (_esBiblioteca) ...[
            const SizedBox(width: 4),
            BotonPildora(
              texto: 'borrar',
              compacto: true,
              fondo: colorFondo,
              color: colorFavorito,
              onTap: () => _borrarDeBiblioteca([c]),
            ),
          ],
          IconButton(
            tooltip: r.esFavorita(c) ? 'Quitar de favoritas' : 'Marcar como favorita',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.favorite,
              color: r.esFavorita(c) ? colorFavorito : colorTextoSuave,
            ),
            onPressed: () => r.alternarFavorita(c),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: colorBoton,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: sonando
              ? const BorderSide(color: colorDurazno, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _eligiendo
              ? () => _alternarMarca(c)
              : _editando
                  ? null
                  : () => _reproducir(lista, i),
          onLongPress: (_eligiendo || _editando)
              ? null
              : () => setState(() {
                    _eligiendo = true;
                    _marcadas.add(c.ruta);
                  }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
            child: Row(
              children: [
                if (_eligiendo)
                  Checkbox(
                    value: marcada,
                    activeColor: colorDurazno,
                    checkColor: colorFondo,
                    onChanged: (_) => _alternarMarca(c),
                  ),
                Miniatura(cancion: c),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: sonando ? colorAcento : colorTexto,
                        ),
                      ),
                      Text(
                        detalle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: colorTextoSuave),
                      ),
                      if (c.album.isNotEmpty)
                        Text(
                          c.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: colorTextoSuave),
                        ),
                    ],
                  ),
                ),
                ?derecha,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _vacio(int total) {
    final sinResultados = total > 0;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(sinResultados ? Icons.search_off : Icons.library_music,
                size: 64, color: colorTextoSuave),
            const SizedBox(height: 12),
            Text(
              sinResultados ? 'Nada coincide con "$_filtro"' : widget.mensajeVacio,
              textAlign: TextAlign.center,
              style: const TextStyle(color: colorTextoSuave),
            ),
            if (!sinResultados && widget.agregar) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colorDurazno,
                  foregroundColor: colorFondo,
                ),
                onPressed: () => mostrarAgregar(context, r),
                icon: const Icon(Icons.add),
                label: const Text('Agregar canciones'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _barraAcciones(Playlist? playlist) {
    final hay = _marcadas.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: _botonGrande(
                Icons.playlist_add, 'Playlist', hay ? _agregarAPlaylist : null),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _botonGrande(
              Icons.favorite,
              'Favoritas',
              hay
                  ? () {
                      r.alternarFavoritas(_marcadas);
                      _salirDeElegir();
                    }
                  : null,
            ),
          ),
          if (playlist != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: _botonGrande(
                Icons.remove_circle_outline,
                'Quitar',
                hay
                    ? () {
                        r.quitarVariasDePlaylist(playlist, Set<String>.of(_marcadas));
                        _salirDeElegir();
                      }
                    : null,
              ),
            ),
          ],
          if (_esBiblioteca) ...[
            const SizedBox(width: 8),
            Expanded(
              child: _botonGrande(
                Icons.delete_outline,
                'Borrar',
                hay
                    ? () => _borrarDeBiblioteca([
                          for (final c in r.biblioteca)
                            if (_marcadas.contains(c.ruta)) c,
                        ])
                    : null,
                colorTextoBoton: colorFavorito,
              ),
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
        final visibles = _visibles();
        final total = _todas().length;
        final playlist = _playlist;
        final enSonido = r.listaActivaId == widget.id;
        final puedeArrastrar =
            _editando && playlist != null && _filtro.trim().isEmpty;

        final Widget cuerpo;
        if (visibles.isEmpty) {
          cuerpo = _vacio(total);
        } else if (puedeArrastrar) {
          // Mantén pulsada una canción y arrástrala para cambiarla de lugar
          cuerpo = ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: visibles.length,
            // onReorderItem ya ajusta la posición nueva al quitar la vieja
            onReorderItem: (viejo, nuevo) =>
                r.reordenarPlaylist(playlist, viejo, nuevo),
            itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
              key: ValueKey(visibles[i].ruta),
              index: i,
              child: _filaCancion(visibles, i, playlist),
            ),
          );
        } else {
          cuerpo = ListView.builder(
            itemCount: visibles.length,
            itemBuilder: (context, i) => _filaCancion(visibles, i, playlist),
          );
        }

        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Column(
                    children: [
                      _cabecera(total, enSonido),
                      const SizedBox(height: 8),
                      _filaBuscar(),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: _botonGrande(
                              Icons.play_arrow,
                              'Reproducir',
                              visibles.isEmpty ? null : () => _reproducir(visibles, 0),
                              principal: true,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 5,
                            child: _botonGrande(
                              Icons.casino_outlined,
                              'Aleatorio',
                              visibles.isEmpty ? null : () => _aleatorio(visibles),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 4,
                            child: _botonGrande(
                              Icons.checklist,
                              _eligiendo ? 'Listo' : 'Elegir',
                              () {
                                if (_eligiendo) {
                                  _salirDeElegir();
                                } else {
                                  setState(() {
                                    _eligiendo = true;
                                    _editando = false;
                                  });
                                }
                              },
                              activo: _eligiendo,
                            ),
                          ),
                        ],
                      ),
                      if (playlist != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _botonGrande(
                                Icons.playlist_add,
                                'Editar playlist',
                                _editarPlaylist,
                                colorTextoBoton: colorAcento,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _botonGrande(
                                Icons.swap_vert,
                                'Modo edición',
                                () => setState(() {
                                  _editando = !_editando;
                                  if (_editando) {
                                    _eligiendo = false;
                                    _marcadas.clear();
                                  }
                                }),
                                activo: _editando,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_editando)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _filtro.trim().isEmpty
                                ? 'Toca la X para quitar una canción de la playlist '
                                    '(no se borra de tu biblioteca). Mantén pulsada '
                                    'una canción y arrástrala para cambiar su lugar.'
                                : 'Borra la búsqueda para poder reordenar. La X sí funciona.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: colorTextoSuave, fontSize: 13),
                          ),
                        ),
                      if (_eligiendo) ...[
                        const SizedBox(height: 8),
                        _filaElegir(visibles),
                      ],
                      const SizedBox(height: 8),
                      Expanded(child: cuerpo),
                      if (_eligiendo) _barraAcciones(playlist),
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
