import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'buscador.dart';
import 'editar_playlist.dart';
import 'main.dart';
import 'orden.dart';
import 'auto_texto.dart';
import 'descargas.dart';

// =============================================================
//  LISTA DE CANCIONES (la usan biblioteca, favoritas, playlists...)
//   - Buscador y botón de orden que va rotando entre criterios
//   - "Elegir": marca varias canciones para actuar sobre todas a la vez
//   - Solo en playlists: "Editar" (quitar con la X, reordenar arrastrando,
//     cambiar nombre y canciones, o borrar la playlist)
// =============================================================
class PantallaLista extends StatefulWidget {
  const PantallaLista({
    super.key,
    required this.reproductor,
    required this.id,
    required this.titulo,
    this.obtener, // las canciones de la lista (no hace falta en playlists)
    this.playlistId, // si es una playlist del usuario
    this.agregar = false, // es la biblioteca: aquí se añade música
    this.permiteOrden = true, // false = el orden es fijo (ej. más escuchadas)
    this.mensajeVacio = 'No hay canciones todavía',
    this.alVolver, // cuando es una de las páginas de inicio
    this.irALaActual = false, // abrir ya bajada hasta la canción que suena
  });

  final Reproductor reproductor;
  final String id; // identifica la lista (para resaltarla y recordar su orden)
  final String titulo;
  final List<Cancion> Function()? obtener;
  final String? playlistId;
  final bool agregar;
  final bool permiteOrden;
  final String mensajeVacio;
  final VoidCallback? alVolver;
  final bool irALaActual;

  @override
  State<PantallaLista> createState() => _PantallaListaState();
}

class _PantallaListaState extends State<PantallaLista> {
  final _busqueda = ControladorBusqueda();
  bool _eligiendo = false;
  bool _editando = false;
  final Set<String> _marcadas = {}; // rutas elegidas
  final _desplazamiento = ScrollController();

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    _busqueda.addListener(_alBuscar);
    if (widget.irALaActual) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _bajarALaActual());
    }
  }

  // Todas las filas miden lo mismo, así que se calcula dónde está
  void _bajarALaActual() {
    if (!mounted || !_desplazamiento.hasClients) return;
    final visibles = _visibles();
    final i = visibles.indexWhere((c) => c.ruta == r.cancionActual?.ruta);
    if (i == -1) return;
    final p = _desplazamiento.position;
    final alto = (p.maxScrollExtent + p.viewportDimension) / visibles.length;
    final centrada = i * alto - (p.viewportDimension - alto) / 2;
    _desplazamiento.jumpTo(centrada.clamp(0.0, p.maxScrollExtent));
  }

  void _alBuscar() => setState(() {});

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
    _desplazamiento.dispose();
    super.dispose();
  }

  // ---------- qué canciones se muestran ----------

  List<Cancion> _todas() {
    final p = _playlist;
    if (_esPlaylist) return p == null ? const [] : r.cancionesDe(p);
    return widget.obtener?.call() ?? const [];
  }

  List<Cancion> _visibles() {
    final lista = _busqueda.filtrarCanciones(r, _todas());
    // Al buscar manda el parecido; al borrar vuelve tu orden
    if (_busqueda.porParecido && !_editando) return lista;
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
    _busqueda.anotarEleccion(lista[indice]);
    // Esta lista (en el orden que se ve) pasa a ser la cola
    r.reproducirLista(widget.id, lista, indice);
    _irAlReproductor();
  }

  void _aleatorio(List<Cancion> lista) {
    if (lista.isEmpty) return;
    if (!r.aleatorio) r.cambiarAleatorio();
    r.reproducirLista(widget.id, lista, Random().nextInt(lista.length));
    _irAlReproductor();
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

  Future<void> _borrarDeBiblioteca(List<Cancion> canciones) async {
    if (canciones.isEmpty) return;
    final uno = canciones.length == 1;
    final si = await preguntar(
      context,
      titulo: uno
          ? '¿Borrar "${canciones.first.titulo}"?'
          : '¿Borrar ${canciones.length} canciones?',
      texto: 'Se quitan de Xly. Tu archivo original no se toca.',
      si: 'Borrar',
      colorSi: colorFavorito,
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
        title: Text('Nueva playlist', style: TextStyle(color: colorTexto)),
        content: TextField(
          controller: controlador,
          autofocus: true,
          style: TextStyle(color: colorTexto),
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
            child: Text('Crear', style: TextStyle(color: colorAcento)),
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

  Future<void> _agregarAPlaylist([List<String>? solo]) async {
    final rutas = solo ?? _rutasElegidas();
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
              leading: Icon(Icons.add, color: colorAcento),
              title: Text('Nueva playlist',
                  style: TextStyle(color: colorAcento)),
              onTap: () => Navigator.pop(hoja, 'nueva'),
            ),
            for (final p in destinos)
              ListTile(
                leading: Icon(Icons.queue_music, color: colorTextoSuave),
                title: Text(p.nombre,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colorTexto)),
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

  Future<void> _borrarPlaylist() async {
    final p = _playlist;
    if (p == null || !await confirmarBorrarPlaylist(context, p)) return;
    if (!mounted) return;
    Navigator.of(context).pop();
    r.borrarPlaylist(p);
  }

  // ---------- piezas de la pantalla ----------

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
                  child: AutoTexto(
                    texto,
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
          icon: Icon(Icons.arrow_back_ios_new, color: colorTexto),
          onPressed: widget.alVolver ?? () => Navigator.of(context).pop(),
        ),
        Expanded(
          child: AutoTexto(
            widget.titulo,
            style: estiloTitulo.copyWith(fontSize: 16),
          ),
        ),
        if (enSonido && r.sonando)
          Padding(
            padding: EdgeInsets.only(right: 6),
            child: Icon(Icons.graphic_eq, color: colorAcento, size: 20),
          ),
        Text(
          textoCanciones(total),
          style: TextStyle(color: colorTextoSuave, fontSize: 13),
        ),
        if (widget.agregar) ...[
          const SizedBox(width: 8),
          r.leyendoArchivos
              ? Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: colorAcento),
                  ),
                )
              : const SizedBox.shrink(),
        ],
      ],
    );
  }

  Widget _filaBuscar() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Buscador(
            controlador: _busqueda,
            universo: () => _busqueda.universoDe(r).values.toList(),
          ),
        ),
        if (widget.permiteOrden) ...[
          const SizedBox(width: 8),
          BotonPildora(
            texto: _busqueda.porParecido && !_editando
                ? 'Parecido'
                : _ordenActivo.etiqueta,
            color: _editando || _busqueda.porParecido
                ? colorTextoSuave
                : colorTexto,
            onTap: _editando || _busqueda.porParecido ? () {} : _siguienteOrden,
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
          onTap: () => setState(() => _marcadas.addAll(
              _busqueda.seguras(visibles).map((c) => c.ruta))),
        ),
        const SizedBox(width: 8),
        BotonPildora(
          texto: 'Ninguna',
          onTap: () => setState(() => _marcadas.removeAll(visibles.map((c) => c.ruta))),
        ),
        const Spacer(),
        Text(
          _marcadas.length == 1 ? '1 elegida' : '${_marcadas.length} elegidas',
          style: TextStyle(color: colorDurazno, fontSize: 15),
        ),
      ],
    );
  }

  Widget _filaCancion(List<Cancion> lista, int i, Playlist? playlist) {
    final c = lista[i];
    final sonando = c.ruta == r.cancionActual?.ruta;
    final marcada = _marcadas.contains(c.ruta);
    final fecha = fechaCorta(r.fechaDe(c));
    final fragmento = _busqueda.fragmentos[c.ruta];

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
          Padding(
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
            Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.lyrics_outlined, size: 18, color: colorTextoSuave),
            ),
          if (sonando && r.sonando)
            Icon(Icons.graphic_eq, color: colorAcento),
          IconButton(
            tooltip: r.esFavorita(c) ? 'Quitar de favoritas' : 'Marcar como favorita',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.favorite,
              color: r.esFavorita(c) ? colorFavorito : colorTextoSuave,
            ),
            onPressed: () => r.alternarFavorita(c),
          ),
          _menuCancion(c),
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
              ? BorderSide(color: colorDurazno, width: 2)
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
          child: Stack(
            children: [
              if (fecha.isNotEmpty)
                Positioned(
                  right: 10,
                  bottom: 3,
                  child: Text(
                    fecha,
                    style: TextStyle(fontSize: 11, color: colorTextoSuave),
                  ),
                ),
              Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 6, 16),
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
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AutoTexto(
                        c.titulo,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: sonando ? colorAcento : colorTexto,
                        ),
                      ),
                      AutoTexto(
                        c.artista,
                        style: TextStyle(fontSize: 13, color: colorTextoSuave),
                      ),
                      if (fragmento != null)
                        Text(
                          '♪ $fragmento',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: colorDurazno),
                        ),
                      if (c.album.isNotEmpty)
                        Text(
                          c.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: colorTextoSuave),
                        ),
                    ],
                  ),
                ),
                ?derecha,
              ],
            ),
          ),
            ],
          ),
        ),
      ),
    );
  }

  // ⋮ de cada canción
  Widget _menuCancion(Cancion c) {
    PopupMenuItem<String> opcion(String valor, IconData icono, String texto,
            [Color? color]) =>
        PopupMenuItem(
          value: valor,
          child: Row(
            children: [
              Icon(icono, size: 20, color: color ?? colorTextoSuave),
              const SizedBox(width: 10),
              Flexible(
                child: Text(texto,
                    style: TextStyle(color: color ?? colorTexto)),
              ),
            ],
          ),
        );
    return PopupMenuButton<String>(
      tooltip: 'Más opciones',
      color: colorBoton,
      icon: Icon(Icons.more_vert, color: colorTextoSuave),
      onSelected: (accion) {
        switch (accion) {
          case 'despues':
            r.reproducirDespues(c);
            _mensaje('Sonará a continuación');
          case 'cola':
            r.agregarACola(c);
            _mensaje('Agregada al final de la cola');
          case 'playlist':
            _agregarAPlaylist([c.ruta]);
          case 'borrar':
            _borrarDeBiblioteca([c]);
        }
      },
      itemBuilder: (context) => [
        opcion('despues', Icons.playlist_play, 'Reproducir a continuación'),
        opcion('cola', Icons.queue_music, 'Agregar a la cola'),
        opcion('playlist', Icons.playlist_add, 'Agregar a playlist'),
        opcion('borrar', Icons.delete_outline, 'Borrar de Xly', colorFavorito),
      ],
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
              sinResultados
                  ? 'Nada coincide con "${_busqueda.resumen}"'
                  : widget.mensajeVacio,
              textAlign: TextAlign.center,
              style: TextStyle(color: colorTextoSuave),
            ),
            if (!sinResultados && widget.agregar) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colorDurazno,
                  foregroundColor: colorFondo,
                ),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PantallaDescargar(reproductor: r),
                )),
                icon: const Icon(Icons.add),
                label: const Text('Añadir música'),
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
                Icons.playlist_add, 'Playlist', hay ? () => _agregarAPlaylist() : null),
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
            _editando && playlist != null && _busqueda.vacia;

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
            controller: _desplazamiento,
            // Fila de muestra: da la misma altura a todas
            prototypeItem: _filaCancion(const [
              Cancion(ruta: '', titulo: 'T', artista: 'A', album: 'B'),
            ], 0, playlist),
            itemCount: visibles.length,
            itemBuilder: (context, i) {
              final fila = _filaCancion(visibles, i, playlist);
              bool dudosa(int n) =>
                  _busqueda.dudosas.contains(visibles[n].ruta);
              if (!dudosa(i) || (i > 0 && dudosa(i - 1))) return fila;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
                    child: Text(
                      i == 0 ? 'Quizás buscabas' : 'Parecidas',
                      style: TextStyle(color: colorDurazno, fontSize: 13),
                    ),
                  ),
                  fila,
                ],
              );
            },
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
                                Icons.edit,
                                _editando ? 'Listo' : 'Editar',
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
                      if (_editando) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _botonGrande(
                                Icons.playlist_add,
                                'Nombre y canciones',
                                _editarPlaylist,
                                colorTextoBoton: colorAcento,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _botonGrande(
                                Icons.delete_outline,
                                'Borrar playlist',
                                _borrarPlaylist,
                                colorTextoBoton: colorFavorito,
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _busqueda.vacia
                                ? 'Mantén pulsada para mover'
                                : 'Borra la búsqueda para mover',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: colorTextoSuave, fontSize: 13),
                          ),
                        ),
                      ],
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
