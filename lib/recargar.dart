import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'buscador.dart';
import 'descargas.dart';
import 'gestor_descargas.dart';
import 'main.dart';
import 'motor_descargas.dart';
import 'invertir.dart';
import 'auto_texto.dart';

// =============================================================
//  RECARGAR MÚSICA (experimental)
//  Vuelve a buscar la letra y la portada de canciones que ya
//  tienes (por ejemplo las bajadas antes de la 1.3.0, o las que
//  agregaste desde tu teléfono) y, si quieres, también el audio.
//  Busca con el título y el artista del archivo, así que puede
//  equivocarse. El trabajo corre en la misma cola de descargas,
//  en segundo plano.
// =============================================================

class PantallaRecargar extends StatefulWidget {
  const PantallaRecargar({
    super.key,
    required this.reproductor,
    this.seleccionInicial = const {},
  });

  final Reproductor reproductor;
  final Set<String> seleccionInicial; // rutas ya marcadas al abrir

  @override
  State<PantallaRecargar> createState() => _PantallaRecargarState();
}

class _PantallaRecargarState extends State<PantallaRecargar> {
  final _gestor = GestorDescargas.instancia;

  late final Set<String> _seleccion = {...widget.seleccionInicial};
  bool _letra = true;
  bool _portada = true;
  bool _datos = true;
  bool _audio = false;
  bool _manuales = false;
  bool _invertir = false;
  bool _revisando = false;
  final _busqueda = ControladorBusqueda();

  @override
  void initState() {
    super.initState();
    _busqueda.addListener(() => setState(() {}));
    _gestor.addListener(_alTerminar);
  }

  // Al terminar la recarga se muestra lo que parece estar al revés
  void _alTerminar() {
    if (!mounted || _revisando || _gestor.invertibles.isEmpty) return;
    if (_gestor.tareas.any((t) => t.recarga != null && t.activa)) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _revisarOrden();
  }

  Future<void> _revisarOrden() async {
    _revisando = true;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PantallaInvertir(reproductor: _r),
    ));
    // Si se cerró sin aplicar, queda el botón para volver
  }

  void _explicarInvertir() {
    showDialog<void>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: const Text('Orden del nombre'),
        content: const Text(
          'Algunas canciones vienen como "Canción - Artista" en lugar de '
          '"Artista - Canción" y así no se encuentran.\n\n'
          'Con "Invertir orden: sí", Xly le da la vuelta a todas las que '
          'elijas.\n\n'
          'Con "no", avisa al terminar cuáles parecen estar al revés, y tú '
          'marcas cuáles cambiar.\n\nSolo MP3, M4A y FLAC.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Ok'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _gestor.removeListener(_alTerminar);
    _busqueda.dispose();
    super.dispose();
  }

  Reproductor get _r => widget.reproductor;

  void _marcar(bool Function(Cancion c) regla) {
    setState(() {
      _seleccion
        ..clear()
        ..addAll(_busqueda
            .seguras(_busqueda.filtrarCanciones(_r, _r.biblioteca))
            .where(regla)
            .map((c) => c.ruta));
    });
  }

  Future<void> _empezar() async {
    final elegidas =
        _r.biblioteca.where((c) => _seleccion.contains(c.ruta)).toList();
    if (elegidas.isEmpty) return;
    if (!(_letra || _portada || _datos || _audio || _invertir)) return;

    final seguir = await preguntar(
      context,
      titulo: 'Recargar ${textoCanciones(elegidas.length)}',
      texto: 'Puede equivocarse. Se reemplaza:'
          '${_letra ? '\n• La letra' : ''}'
          '${_portada ? '\n• La portada' : ''}'
          '${_datos ? '\n• Nombre, artista y álbum' : ''}'
          '${_audio ? '\n• El audio, solo si hay una versión segura' : ''}'
          '${_invertir ? '\n• El orden: se intercambian nombre y artista' : ''}',
      si: 'Recargar',
    );
    if (!seguir || !mounted) return;

    // Bajar audio usa yt-dlp: se pide el aviso legal y se prepara
    if (_audio) {
      if (!await confirmarAviso(context)) return;
      try {
        await MotorDescargas.instancia.iniciar();
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(claveAvisarDescargas) ?? true) {
      await MotorDescargas.instancia.permisoNotificaciones();
    }
    if (!mounted) return;

    _gestor.encolarRecarga(
      reproductor: _r,
      opciones: OpcionesRecarga(
        canciones: elegidas,
        letra: _letra,
        portada: _portada,
        datos: _datos,
        audio: _audio,
        reemplazarLetrasManuales: _manuales,
        invertir: _invertir,
      ),
    );
    _revisando = false;
    setState(() {
      _seleccion.clear();
      _invertir = false; // que no se invierta dos veces sin querer
    });
  }

  Widget _fila(String nombre, bool activa, VoidCallback onTap, {String? nota}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          color: colorBoton,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: Text(
                  '$nombre: ${activa ? 'sí' : 'no'}',
                  style: TextStyle(
                    color: activa ? colorAcento : colorTextoSuave,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (nota != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Text(nota,
                style: TextStyle(color: colorTextoSuave, fontSize: 13)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: ListenableBuilder(
                listenable: Listenable.merge([_r, _gestor]),
                builder: (context, _) {
                  final canciones = _r.biblioteca;
                  final tandas = _gestor.tareas
                      .where((t) => t.recarga != null)
                      .toList()
                      .reversed
                      .take(2)
                      .toList();
                  final hayTandaActiva = tandas.any((t) => t.activa);
                  final sePuede = _seleccion.isNotEmpty &&
                      (_letra || _portada || _datos || _audio || _invertir) &&
                      !hayTandaActiva;
                  return Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Volver',
                            icon: Icon(Icons.arrow_back_ios_new,
                                color: colorTexto),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: AutoTexto('RECARGAR MÚSICA',
                                style: estiloTitulo.copyWith(fontSize: 14)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView(
                          children: [
                            Text(
                              'Experimental: busca por título y artista, puede equivocarse.',
                              style: TextStyle(
                                  color: colorTextoSuave, fontSize: 14),
                            ),
                            const SizedBox(height: 10),
                            _fila('Recargar letra', _letra,
                                () => setState(() => _letra = !_letra)),
                            const SizedBox(height: 6),
                            _fila(
                              'Recargar portada',
                              _portada,
                              () => setState(() => _portada = !_portada),
                              nota: 'Solo MP3, M4A y FLAC',
                            ),
                            const SizedBox(height: 6),
                            _fila(
                              'Recargar nombre y álbum',
                              _datos,
                              () => setState(() => _datos = !_datos),
                              nota: 'Solo MP3, M4A y FLAC',
                            ),
                            const SizedBox(height: 6),
                            _fila(
                              'Recargar también la música',
                              _audio,
                              () => setState(() => _audio = !_audio),
                              nota: _audio
                                  ? 'Reemplaza el archivo si hay una versión segura'
                                  : null,
                            ),
                            const SizedBox(height: 6),
                            _fila(
                              'Reemplazar letras puestas a mano',
                              _manuales,
                              () => setState(() => _manuales = !_manuales),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: _fila(
                                    'Invertir orden',
                                    _invertir,
                                    () => setState(
                                        () => _invertir = !_invertir),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Qué es esto',
                                  icon: Icon(Icons.info_outline,
                                      color: colorTextoSuave),
                                  onPressed: _explicarInvertir,
                                ),
                              ],
                            ),
                            if (_gestor.invertibles.isNotEmpty &&
                                !hayTandaActiva)
                              TextButton(
                                onPressed: _revisarOrden,
                                child: Text(
                                    'Revisar orden (${_gestor.invertibles.length})'),
                              ),
                            const SizedBox(height: 12),
                            Text(
                              'Canciones (${_seleccion.length} de ${canciones.length})',
                              style: estiloTitulo.copyWith(fontSize: 12),
                            ),
                            const SizedBox(height: 8),
                            Buscador(
                              controlador: _busqueda,
                              universo: () =>
                                  _busqueda.universoDe(_r).values.toList(),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                BotonPildora(
                                  texto: 'Todas',
                                  compacto: true,
                                  onTap: () => _marcar((_) => true),
                                ),
                                BotonPildora(
                                  texto: 'Ninguna',
                                  compacto: true,
                                  onTap: () => setState(_seleccion.clear),
                                ),
                                BotonPildora(
                                  texto: 'Sin letra',
                                  compacto: true,
                                  onTap: () => _marcar((c) => c.letra.isEmpty),
                                ),
                                BotonPildora(
                                  texto: 'Sin portada',
                                  compacto: true,
                                  onTap: () => _marcar((c) => c.portada == null),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            if (canciones.isEmpty)
                              Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  'Todavía no hay canciones en tu biblioteca',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: colorTextoSuave),
                                ),
                              ),
                            for (final c
                                in _busqueda.filtrarCanciones(_r, canciones))
                              CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                activeColor: colorAcento,
                                checkColor: colorFondo,
                                value: _seleccion.contains(c.ruta),
                                onChanged: (marcada) => setState(() {
                                  if (marcada == true) {
                                    _seleccion.add(c.ruta);
                                  } else {
                                    _seleccion.remove(c.ruta);
                                  }
                                }),
                                title: AutoTexto(
                                  c.titulo,
                                  style: TextStyle(
                                      color: colorTexto, fontSize: 16),
                                ),
                                subtitle: AutoTexto(
                                  '${c.artista} · '
                                  '${c.letra.isEmpty ? 'sin letra' : 'con letra'} · '
                                  '${c.portada == null ? 'sin portada' : 'con portada'}',
                                  style: TextStyle(
                                      color: colorTextoSuave, fontSize: 13),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final t in tandas)
                        TarjetaTarea(
                          tarea: t,
                          alCancelar: () => _gestor.cancelar(t),
                        ),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: colorDurazno,
                            foregroundColor: colorFondo,
                            disabledBackgroundColor: colorBoton,
                            disabledForegroundColor: colorTextoSuave,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: sePuede ? _empezar : null,
                          child: Text(
                            hayTandaActiva
                                ? 'Recargando...'
                                : 'Recargar (${_seleccion.length})',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
