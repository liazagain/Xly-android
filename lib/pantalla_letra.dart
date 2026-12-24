import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'busqueda.dart';
import 'letras.dart';
import 'lrc.dart';
import 'main.dart';

// =============================================================
//  PANTALLA DE LETRA (se abre al tocar la letra)
//  Letra completa + Pegar, Re-sincronizar, Editar y Borrar.
//  Desde aquí se abren las pantallas Sincronizar y Editar.
// =============================================================
class PantallaLetra extends StatefulWidget {
  const PantallaLetra({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaLetra> createState() => _PantallaLetraState();
}

class _PantallaLetraState extends State<PantallaLetra> {
  Reproductor get r => widget.reproductor;

  final _claveActual = GlobalKey(); // la línea que está sonando
  int _ultimaLinea = -1;

  // Las líneas de la canción actual. Se guardan para no releer el archivo
  // en cada redibujado (la pantalla se redibuja varias veces por segundo).
  Cancion? _deCancion;
  List<LineaEditable> _lineas = const [];

  List<LineaEditable> _lineasDe(Cancion c) {
    if (!identical(c, _deCancion)) {
      _deCancion = c;
      _ultimaLinea = -1;
      _lineas = c.letra.isNotEmpty
          ? [for (final l in c.letra) LineaEditable(l.tiempo, l.texto)]
          : leerLineas(r.textoLetra(c.ruta)); // letra sin sincronizar
    }
    return _lineas;
  }

  // Copia de las líneas, para que cancelar no cambie nada
  List<LineaEditable> _copia(List<LineaEditable> lineas) =>
      [for (final l in lineas) LineaEditable(l.tiempo, l.texto)];

  Future<void> _pegar(Cancion cancion) async {
    final portapapeles = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final texto = (portapapeles?.text ?? '').trim();
    final lineas = leerLineas(texto);
    if (lineas.isEmpty) {
      _avisar('No hay nada copiado');
      return;
    }
    if (_lineasDe(cancion).isNotEmpty &&
        !await preguntar(context,
            titulo: '¿Reemplazar la letra?',
            texto: 'Se cambia la letra de "${cancion.titulo}".',
            si: 'Reemplazar')) {
      return;
    }
    // Si ya traía tiempos (.lrc) se guarda tal cual
    final conTiempo = lineas.first.tiempo != null;
    final guardada = await r.guardarLetra(
        cancion.ruta, conTiempo ? texto : escribirLetra(lineas));
    if (guardada && !conTiempo && mounted) {
      _avisar('Pegada. Toca Re-sincronizar');
    }
  }

  bool _buscando = false;

  Future<void> _buscarEnInternet(Cancion c) async {
    if (_lineasDe(c).isNotEmpty &&
        !await preguntar(context,
            titulo: '¿Reemplazar la letra?',
            texto: 'Se cambia la letra de "${c.titulo}".',
            si: 'Buscar')) {
      return;
    }
    if (!mounted) return;
    setState(() => _buscando = true);
    String? lrc;
    try {
      lrc = await buscarLetraSincronizada(
        titulos: [c.titulo, tituloBase(c.titulo)],
        artistas: [artistaPrincipal(c.artista), c.artista],
        album: c.album,
        duracion: c.duracion,
      );
    } catch (_) {} // sin conexión: se avisa abajo
    final guardada = lrc != null && await r.guardarLetra(c.ruta, lrc);
    if (!mounted) return;
    setState(() => _buscando = false);
    _avisar(guardada
        ? 'Letra encontrada: ${c.titulo}'
        : 'No encontré letra sincronizada. Revisa tu conexión');
  }

  Future<void> _cargarArchivo(Cancion cancion) async {
    if (_lineasDe(cancion).isNotEmpty &&
        !await preguntar(context,
            titulo: '¿Reemplazar la letra?',
            texto: 'Se cambia la letra de "${cancion.titulo}".',
            si: 'Elegir archivo')) {
      return;
    }
    await r.cargarLetraManual();
  }

  Future<void> _borrar(Cancion cancion) async {
    final seguro = await preguntar(context,
        titulo: '¿Borrar la letra?',
        texto: cancion.titulo,
        si: 'Borrar',
        colorSi: colorFavorito);
    if (seguro) await r.borrarLetra(cancion.ruta);
  }

  void _avisar(String mensaje) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensaje)));
  }

  void _abrir(Widget pantalla) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => pantalla));
  }

  // Deja la línea actual a la vista
  void _seguir(int linea) {
    if (linea == _ultimaLinea) return;
    _ultimaLinea = linea;
    mostrarEnPantalla(_claveActual);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: r,
          builder: (context, _) {
            final cancion = r.cancionActual;
            final lineas =
                cancion == null ? <LineaEditable>[] : _lineasDe(cancion);
            final sincronizada =
                lineas.isNotEmpty && lineas.first.tiempo != null;
            // La última línea cuyo tiempo ya pasó
            final ahora = sincronizada
                ? lineas.lastIndexWhere((l) => l.tiempo! <= r.posicionOida)
                : -1;
            _seguir(ahora);

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                children: [
                  const EncabezadoLetra('LETRA'),
                  Text(
                    cancion?.titulo ?? 'Nada sonando',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, color: colorTexto),
                  ),
                  Text(
                    cancion?.artista ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14, color: colorTextoSuave),
                  ),
                  if (lineas.isNotEmpty && !sincronizada)
                    Text('Sin sincronizar',
                        style: TextStyle(fontSize: 13, color: colorDurazno)),
                  const SizedBox(height: 8),
                  Expanded(child: _letra(lineas, ahora)),
                  const SizedBox(height: 8),
                  Row(children: [
                    BotonLetra(
                      'Pegar letra',
                      cancion == null ? null : () => _pegar(cancion),
                    ),
                    const SizedBox(width: 8),
                    BotonLetra(
                      'Cargar .lrc',
                      cancion == null ? null : () => _cargarArchivo(cancion),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    BotonLetra(
                      _buscando ? 'Buscando...' : 'Buscar letra',
                      cancion == null || _buscando
                          ? null
                          : () => _buscarEnInternet(cancion),
                    ),
                    const SizedBox(width: 8),
                    BotonLetra(
                      'Re-sincronizar',
                      lineas.isEmpty
                          ? null
                          : () => _abrir(PantallaSincronizar(
                                reproductor: r,
                                ruta: cancion!.ruta,
                                lineas: _copia(lineas),
                              )),
                      destacado: true,
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    BotonLetra(
                      'Editar letra',
                      cancion == null
                          ? null
                          : () => _abrir(PantallaEditarLetra(
                                reproductor: r,
                                ruta: cancion.ruta,
                                lineas: _copia(lineas),
                              )),
                    ),
                    const SizedBox(width: 8),
                    BotonLetra(
                      'Borrar letra',
                      lineas.isEmpty ? null : () => _borrar(cancion!),
                      color: colorFavorito,
                    ),
                  ]),
                  const SizedBox(height: 8),
                  _controles(),
                  _retraso(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _letra(List<LineaEditable> lineas, int ahora) {
    if (lineas.isEmpty) {
      return Center(
        child: Text(
          'Sin letra',
          textAlign: TextAlign.center,
          style: TextStyle(color: colorTextoSuave, fontSize: 16),
        ),
      );
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lineas.length; i++)
            Padding(
              key: i == ahora ? _claveActual : null,
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
              child: Text(
                lineas[i].texto.isEmpty ? '♪' : lineas[i].texto,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  color: i == ahora ? colorAcento : colorTextoSuave,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Audífonos lentos:  Retraso  −  200 ms  +
  Widget _retraso() {
    final estilo = TextStyle(color: colorTextoSuave, fontSize: 13);
    Widget boton(IconData icono, String ayuda, int paso) => IconButton(
          icon: Icon(icono, color: colorTextoSuave),
          tooltip: ayuda,
          onPressed: () => r.cambiarRetrasoAudio(r.retrasoAudio + paso),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('Retraso de audífonos', style: estilo),
        boton(Icons.remove, 'La letra va atrasada', -50),
        Text('${r.retrasoAudio} ms', style: estilo),
        boton(Icons.add, 'La letra va adelantada', 50),
      ],
    );
  }

  // 1:02   ⏮  ⏸  ⏭   2:50
  Widget _controles() {
    final estilo = TextStyle(color: colorTextoSuave, fontSize: 13);
    return Row(
      children: [
        Text(formato(r.posicion), style: estilo),
        const Spacer(),
        BotonRedondo(
          icono: Icons.skip_previous_rounded,
          tamano: 44,
          tooltip: 'Anterior',
          onTap: r.actual == null ? null : r.anterior,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: r.sonando ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tamano: 56,
          fondo: colorDurazno,
          color: colorFondo,
          onTap: r.playPausa,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: Icons.skip_next_rounded,
          tamano: 44,
          tooltip: 'Siguiente',
          onTap: r.siguiente,
        ),
        const Spacer(),
        Text(formato(r.duracion), style: estilo),
      ],
    );
  }
}

// =============================================================
//  SINCRONIZAR: tocas MARCAR cuando empieza cada línea
// =============================================================
class PantallaSincronizar extends StatefulWidget {
  const PantallaSincronizar({
    super.key,
    required this.reproductor,
    required this.ruta,
    required this.lineas,
  });

  final Reproductor reproductor;
  final String ruta; // la canción que se está sincronizando
  final List<LineaEditable> lineas;

  @override
  State<PantallaSincronizar> createState() => _PantallaSincronizarState();
}

class _PantallaSincronizarState extends State<PantallaSincronizar> {
  Reproductor get r => widget.reproductor;

  late final Sincronizador _sync = Sincronizador(widget.lineas);
  final _claveElegida = GlobalKey();

  bool get _esLaCancion => r.cancionActual?.ruta == widget.ruta;

  @override
  void initState() {
    super.initState();
    // Si la canción termina no queremos que salte a la siguiente
    r.detenerAlTerminar = true;
    // Empieza desde el principio (después de dibujar la pantalla)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_esLaCancion) return;
      await r.buscar(Duration.zero);
      await r.reanudar();
    });
  }

  @override
  void dispose() {
    r.detenerAlTerminar = false;
    super.dispose();
  }

  void _marcar() {
    // Sonando, se marca lo que se oye; en pausa, la posición tal cual
    setState(() => _sync.marcar(r.sonando ? r.posicionOida : r.posicion));
    mostrarEnPantalla(_claveElegida);
  }

  void _deshacer() {
    setState(_sync.deshacer);
    mostrarEnPantalla(_claveElegida);
  }

  // Tocar una línea: se marca desde ahí, un par de segundos antes
  void _elegir(int i) {
    setState(() => _sync.indice = i);
    var t = Duration.zero;
    for (var j = i; j >= 0; j--) {
      final tiempo = _sync.lineas[j].tiempo;
      if (tiempo != null) {
        t = tiempo - const Duration(seconds: 2);
        break;
      }
    }
    if (_esLaCancion) r.buscar(t < Duration.zero ? Duration.zero : t);
  }

  void _atrasar() {
    final t = r.posicion - const Duration(seconds: 5);
    r.buscar(t < Duration.zero ? Duration.zero : t);
  }

  Future<void> _volverALaCancion() async {
    final i = r.cola.indexWhere((c) => c.ruta == widget.ruta);
    if (i == -1) {
      Navigator.of(context).pop();
    } else {
      await r.reproducir(i);
    }
  }

  Future<void> _guardar() async {
    if (_sync.sinTiempo > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Faltan ${_sync.sinTiempo} líneas por marcar')));
      return;
    }
    if (_sync.marcadas < _sync.lineas.length &&
        !await preguntar(context,
            titulo: '¿Guardar así?',
            texto: 'Marcaste ${_sync.marcadas} de ${_sync.lineas.length} '
                'líneas. Las demás conservan su tiempo anterior.',
            si: 'Guardar')) {
      return;
    }
    final guardada =
        await r.guardarLetra(widget.ruta, escribirLetra(_sync.lineas));
    if (guardada && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ProtegerCambios(
      hayCambios: () => _sync.hayCambios,
      child: Scaffold(
        body: SafeArea(
          child: ListenableBuilder(
            listenable: r,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                children: [
                  EncabezadoLetra(
                    'SINCRONIZAR',
                    derecha: Text(
                      marcaDeTiempo(r.posicion),
                      style: TextStyle(color: colorDurazno, fontSize: 18),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Marca al empezar cada línea',
                        style:
                            TextStyle(color: colorTextoSuave, fontSize: 13)),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _sync.terminado
                              ? '¡Listo! Toca Guardar'
                              : 'Línea ${_sync.indice + 1} de '
                                  '${_sync.lineas.length}',
                          style: TextStyle(
                              color: colorDurazno, fontSize: 14),
                        ),
                      ),
                      TextButton(
                        onPressed: _sync.hayCambios ? _guardar : null,
                        child: const Text('Guardar'),
                      ),
                    ],
                  ),
                  Expanded(
                    child: ListaDeLineas(
                      lineas: _sync.lineas,
                      elegida: _sync.indice,
                      claveElegida: _claveElegida,
                      alTocar: _elegir,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    if (!_esLaCancion)
                      BotonLetra(
                          'Volver a esta canción', _volverALaCancion,
                          destacado: true, alto: 60)
                    else
                      // Marca al apoyar el dedo (no al soltarlo): más preciso
                      BotonLetra(
                        'MARCAR',
                        _sync.terminado ? null : () {},
                        alApoyar: _sync.terminado ? null : _marcar,
                        destacado: true,
                        alto: 60,
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    BotonLetra(
                        'Deshacer', _sync.hayCambios ? _deshacer : null),
                    const SizedBox(width: 8),
                    BotonLetra('-5 s', _esLaCancion ? _atrasar : null),
                    const SizedBox(width: 8),
                    BotonLetra(r.sonando ? 'Pausa' : 'Seguir',
                        _esLaCancion ? r.playPausa : null),
                  ]),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================
//  EDITAR LETRA: cambiar, añadir y borrar líneas
// =============================================================
class PantallaEditarLetra extends StatefulWidget {
  const PantallaEditarLetra({
    super.key,
    required this.reproductor,
    required this.ruta,
    required this.lineas,
  });

  final Reproductor reproductor;
  final String ruta;
  final List<LineaEditable> lineas;

  @override
  State<PantallaEditarLetra> createState() => _PantallaEditarLetraState();
}

class _PantallaEditarLetraState extends State<PantallaEditarLetra> {
  // Sin letra: se empieza con una línea vacía
  late final List<LineaEditable> _lineas =
      widget.lineas.isEmpty ? [LineaEditable(null, '')] : widget.lineas;
  late final _campo = TextEditingController(text: _lineas.first.texto);
  final _foco = FocusNode();
  final _claveElegida = GlobalKey();
  int _elegida = 0;
  bool _cambiada = false;

  @override
  void dispose() {
    _campo.dispose();
    _foco.dispose();
    super.dispose();
  }

  void _elegir(int i) {
    setState(() => _elegida = i);
    _campo.text = _lineas.isEmpty ? '' : _lineas[i].texto;
  }

  void _lineaAbajo() {
    final nueva = _lineas.isEmpty
        ? LineaEditable(null, '')
        : LineaEditable(tiempoParaLineaNueva(_lineas, _elegida), '');
    final donde = _lineas.isEmpty ? 0 : _elegida + 1;
    _lineas.insert(donde, nueva);
    _cambiada = true;
    _elegir(donde);
    _foco.requestFocus();
    mostrarEnPantalla(_claveElegida);
  }

  void _borrarLinea() {
    _lineas.removeAt(_elegida);
    _cambiada = true;
    _elegir(_elegida >= _lineas.length && _elegida > 0
        ? _elegida - 1
        : _elegida);
  }

  Future<void> _guardar() async {
    final guardada = await widget.reproductor
        .guardarLetra(widget.ruta, escribirLetra(_lineas));
    if (guardada && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final hayTexto = _lineas.any((l) => l.texto.trim().isNotEmpty);
    return ProtegerCambios(
      hayCambios: () => _cambiada,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                const EncabezadoLetra('EDITAR LETRA'),
                TextField(
                  controller: _campo,
                  focusNode: _foco,
                  enabled: _lineas.isNotEmpty,
                  style: TextStyle(color: colorTexto, fontSize: 18),
                  decoration: InputDecoration(
                    hintText: 'Escribe la línea...',
                    filled: true,
                    fillColor: colorBoton,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: colorDurazno),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide:
                          BorderSide(color: colorDurazno, width: 2),
                    ),
                  ),
                  onChanged: (texto) => setState(() {
                    _lineas[_elegida].texto = texto;
                    _cambiada = true;
                  }),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  BotonLetra('+ Línea abajo', _lineaAbajo),
                  const SizedBox(width: 8),
                  BotonLetra(
                    'Borrar línea',
                    _lineas.isEmpty ? null : _borrarLinea,
                    color: colorFavorito,
                  ),
                ]),
                const SizedBox(height: 8),
                Expanded(
                  child: ListaDeLineas(
                    lineas: _lineas,
                    elegida: _elegida,
                    claveElegida: _claveElegida,
                    alTocar: _elegir,
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  BotonLetra(
                      'Cancelar', () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 8),
                  BotonLetra(
                    'Guardar',
                    _cambiada && hayTexto ? _guardar : null,
                    destacado: true,
                  ),
                ]),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================
//  PIEZAS COMPARTIDAS
// =============================================================

// Desplaza la lista hasta que se vea lo que tiene esa clave
void mostrarEnPantalla(GlobalKey clave) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final contexto = clave.currentContext;
    if (contexto == null) return;
    Scrollable.ensureVisible(
      contexto,
      alignment: 0.35,
      duration: const Duration(milliseconds: 250),
    );
  });
}

// Al volver atrás con cambios sin guardar, pregunta antes de salir
class ProtegerCambios extends StatelessWidget {
  const ProtegerCambios(
      {super.key, required this.hayCambios, required this.child});

  final bool Function() hayCambios;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (yaSalio, _) async {
        if (yaSalio) return;
        final salir = !hayCambios() ||
            await preguntar(context,
                titulo: '¿Salir sin guardar?',
                texto: 'Los cambios se van a perder.',
                si: 'Salir');
        if (salir && context.mounted) Navigator.of(context).pop();
      },
      child: child,
    );
  }
}

// <  TÍTULO                 (algo a la derecha)
class EncabezadoLetra extends StatelessWidget {
  const EncabezadoLetra(this.titulo, {super.key, this.derecha});

  final String titulo;
  final Widget? derecha;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Volver',
          icon: Icon(Icons.arrow_back, color: colorTexto),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Expanded(
          child: Text(titulo, style: estiloTitulo.copyWith(fontSize: 12)),
        ),
        ?derecha,
      ],
    );
  }
}

// Lista de líneas con su tiempo; la elegida lleva borde
class ListaDeLineas extends StatelessWidget {
  const ListaDeLineas({
    super.key,
    required this.lineas,
    required this.elegida,
    required this.claveElegida,
    required this.alTocar,
  });

  final List<LineaEditable> lineas;
  final int elegida;
  final GlobalKey claveElegida;
  final void Function(int indice) alTocar;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          for (var i = 0; i < lineas.length; i++)
            Padding(
              key: i == elegida ? claveElegida : null,
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: colorBoton,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: i == elegida
                      ? BorderSide(color: colorDurazno, width: 2)
                      : BorderSide.none,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => alTocar(i),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Text(
                          marcaDeTiempo(lineas[i].tiempo),
                          style: TextStyle(
                              color: colorDurazno, fontSize: 13),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            lineas[i].texto.isEmpty ? '♪' : lineas[i].texto,
                            style: TextStyle(
                                color: colorTexto, fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// Botón rectangular que ocupa su parte de la fila
class BotonLetra extends StatelessWidget {
  const BotonLetra(
    this.texto,
    this.onTap, {
    super.key,
    this.destacado = false,
    this.color,
    this.alto = 46,
    this.alApoyar,
  });

  final String texto;
  final VoidCallback? onTap; // null = desactivado
  final bool destacado; // fondo color durazno
  final Color? color; // null = el de la paleta
  final double alto;
  final VoidCallback? alApoyar; // se llama apenas el dedo toca el botón

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Material(
          color: destacado ? colorDurazno : colorBoton,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onTapDown: alApoyar == null ? null : (_) => alApoyar!(),
            child: Container(
              height: alto,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  texto,
                  style: TextStyle(
                    fontSize: 16,
                    color: destacado ? colorFondo : color ?? colorTexto,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
