import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'descargas.dart';
import 'gestor_descargas.dart';
import 'main.dart';
import 'motor_descargas.dart';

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

  Reproductor get _r => widget.reproductor;

  void _marcar(bool Function(Cancion c) regla) {
    setState(() {
      _seleccion
        ..clear()
        ..addAll(_r.biblioteca.where(regla).map((c) => c.ruta));
    });
  }

  Future<void> _empezar() async {
    final elegidas =
        _r.biblioteca.where((c) => _seleccion.contains(c.ruta)).toList();
    if (elegidas.isEmpty) return;
    if (!(_letra || _portada || _datos || _audio)) return;

    final seguir = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('Recargar ${textoCanciones(elegidas.length)}',
            style: const TextStyle(color: colorTexto)),
        content: SingleChildScrollView(
          child: Text(
            'Función experimental. Se busca con el título y el artista de '
            'cada archivo, así que puede equivocarse, sobre todo si las '
            'etiquetas están mal. Prueba primero con pocas canciones.\n\n'
            '${_letra ? 'Las letras encontradas reemplazan a las que ya tenga la canción.\n' : ''}'
            '${_portada ? 'La portada se cambia por la del catálogo (MP3, M4A y FLAC).\n' : ''}'
            '${_datos ? 'El nombre, artista y álbum se reemplazan por los del catálogo.\n' : ''}'
            '${_audio ? 'El audio se reemplaza solo si se encuentra una versión segura; si falla, queda el original.\n' : ''}',
            style: const TextStyle(color: colorTextoSuave),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: const Text('Recargar', style: TextStyle(color: colorAcento)),
          ),
        ],
      ),
    );
    if (seguir != true || !mounted) return;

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
      ),
    );
    setState(_seleccion.clear);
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
                style: const TextStyle(color: colorTextoSuave, fontSize: 13)),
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
                      (_letra || _portada || _datos || _audio) &&
                      !hayTandaActiva;
                  return Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Volver',
                            icon: const Icon(Icons.arrow_back_ios_new,
                                color: colorTexto),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: Text('RECARGAR MÚSICA',
                                style: estiloTitulo.copyWith(fontSize: 14)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView(
                          children: [
                            const Text(
                              'Experimental: vuelve a buscar la letra, la portada, '
                              'el nombre y el álbum de canciones que ya tienes. Busca con el título y el '
                              'artista del archivo y puede no ser exacta.',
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
                              nota: 'Solo MP3, M4A y FLAC pueden cambiar de portada',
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
                                  ? 'Vuelve a bajar el audio y reemplaza el archivo. '
                                      'Si no hay una versión segura, no lo toca'
                                  : null,
                            ),
                            const SizedBox(height: 6),
                            _fila(
                              'Reemplazar letras puestas a mano',
                              _manuales,
                              () => setState(() => _manuales = !_manuales),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Canciones (${_seleccion.length} de ${canciones.length})',
                              style: estiloTitulo.copyWith(fontSize: 12),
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
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  'Todavía no hay canciones en tu biblioteca',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: colorTextoSuave),
                                ),
                              ),
                            for (final c in canciones)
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
                                title: Text(
                                  c.titulo,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: colorTexto, fontSize: 16),
                                ),
                                subtitle: Text(
                                  '${c.artista} · '
                                  '${c.letra.isEmpty ? 'sin letra' : 'con letra'} · '
                                  '${c.portada == null ? 'sin portada' : 'con portada'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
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
