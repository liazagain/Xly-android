import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gestor_descargas.dart';
import 'main.dart';
import 'motor_descargas.dart';

// =============================================================
//  DESCARGAR MÚSICA (pantalla)
//  Las descargas viven en GestorDescargas (gestor_descargas.dart):
//  aquí solo se piden y se ve cómo van. Puedes salir de esta
//  pantalla y seguir usando Xly mientras bajan.
// =============================================================

const _claveAviso = 'avisoDescargasAceptado';
const _claveFormato = 'descargaFormato';
const _claveLetra = 'descargaLetra';

const textoAviso =
    'Xly es un reproductor de música. Esta función sirve para guardar música '
    'que tengas derecho a tener: tus propias canciones, contenido con licencia '
    'libre (Creative Commons), dominio público o con permiso de quien lo publicó.\n\n'
    'Xly no tiene como objetivo piratear música ni saltarse los derechos de '
    'autor, y no promueve hacerlo, igual que yt-dlp no fue hecho para eso. '
    'Descargar contenido protegido sin autorización puede ir contra los '
    'términos de YouTube y contra las leyes de tu país.\n\n'
    'Tú eres responsable de lo que descargas.';

// =============================================================
//  AVISO (se muestra la primera vez que se abre Descargar)
// =============================================================

// true = ya aceptó (ahora o antes)
Future<bool> confirmarAviso(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_claveAviso) == true) return true;
  if (!context.mounted) return false;

  final acepto = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogo) => AlertDialog(
      backgroundColor: colorBoton,
      title: const Text('Antes de descargar',
          style: TextStyle(color: colorTexto)),
      content: const SingleChildScrollView(
        child: Text(textoAviso, style: TextStyle(color: colorTextoSuave)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogo, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogo, true),
          child: const Text('Entiendo', style: TextStyle(color: colorAcento)),
        ),
      ],
    ),
  );
  if (acepto == true) await prefs.setBool(_claveAviso, true);
  return acepto == true;
}

// =============================================================
//  OPCIONES: notificaciones de descargas
// =============================================================

// Interruptor para el panel de Opciones
class InterruptorAvisos extends StatefulWidget {
  const InterruptorAvisos({super.key});

  @override
  State<InterruptorAvisos> createState() => _InterruptorAvisosState();
}

class _InterruptorAvisosState extends State<InterruptorAvisos> {
  bool _activo = true;
  String _problema = '';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _activo = prefs.getBool(claveAvisarDescargas) ?? true);
      }
    });
  }

  Future<void> _cambiar(bool valor) async {
    if (valor) {
      // Para activarlo hace falta el permiso de notificaciones
      final permitido = await MotorDescargas.instancia.permisoNotificaciones();
      if (!permitido) {
        if (mounted) {
          setState(() => _problema =
              'Sin permiso de notificaciones. Actívalo en los ajustes de Android para Xly');
        }
        return;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(claveAvisarDescargas, valor);
    if (mounted) {
      setState(() {
        _activo = valor;
        _problema = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      activeThumbColor: colorAcento,
      title: const Text('Notificaciones de descargas',
          style: TextStyle(color: colorTexto)),
      subtitle: Text(
        _problema.isNotEmpty
            ? _problema
            : _activo
                ? 'Muestra el avance y avisa al terminar'
                : 'Sin avisos. Las descargas siguen en segundo plano con una '
                    'notificación mínima que Android exige',
        style: TextStyle(
          color: _problema.isNotEmpty ? colorFavorito : colorTextoSuave,
        ),
      ),
      value: _activo,
      onChanged: _cambiar,
    );
  }
}

// =============================================================
//  OPCIONES: elegir antes de descargar
// =============================================================

// Interruptor para el panel de Opciones
class InterruptorElegir extends StatefulWidget {
  const InterruptorElegir({super.key});

  @override
  State<InterruptorElegir> createState() => _InterruptorElegirState();
}

class _InterruptorElegirState extends State<InterruptorElegir> {
  bool _activo = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _activo = prefs.getBool(claveElegirAntes) ?? true);
      }
    });
  }

  Future<void> _cambiar(bool valor) async {
    setState(() => _activo = valor);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(claveElegirAntes, valor);
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      activeThumbColor: colorAcento,
      title: const Text('Elegir antes de descargar',
          style: TextStyle(color: colorTexto)),
      subtitle: Text(
        _activo
            ? 'Al buscar por nombre muestra hasta 3 opciones con portada'
            : 'Descarga directo la mejor coincidencia',
        style: const TextStyle(color: colorTextoSuave),
      ),
      value: _activo,
      onChanged: _cambiar,
    );
  }
}

// =============================================================
//  PANTALLA
// =============================================================

class PantallaDescargar extends StatefulWidget {
  const PantallaDescargar({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaDescargar> createState() => _PantallaDescargarState();
}

class _PantallaDescargarState extends State<PantallaDescargar> {
  final _enlace = TextEditingController();
  final _motor = MotorDescargas.instancia;
  final _gestor = GestorDescargas.instancia;

  bool _preparando = true;
  String _formato = 'mp3'; // mp3, ogg o flac
  bool _conLetra = true;
  bool _avisar = true;
  String _mensaje = '';
  bool _mensajeEsError = false;
  String _versionYtDlp = '';

  void _poner(VoidCallback cambio) {
    if (mounted) setState(cambio);
  }

  @override
  void initState() {
    super.initState();
    _cargarPreferencias();
    _gestor.cargarLimite();
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrancar());
  }

  @override
  void dispose() {
    _enlace.dispose();
    super.dispose();
  }

  // ---------- preferencias (se recuerdan entre usos) ----------

  Future<void> _cargarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    final guardado = prefs.getString(_claveFormato);
    _poner(() {
      if (guardado != null && const ['mp3', 'ogg', 'flac'].contains(guardado)) {
        _formato = guardado;
      }
      _conLetra = prefs.getBool(_claveLetra) ?? true;
      _avisar = prefs.getBool(claveAvisarDescargas) ?? true;
    });
  }

  Future<void> _guardarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_claveFormato, _formato);
    await prefs.setBool(_claveLetra, _conLetra);
    await prefs.setBool(claveAvisarDescargas, _avisar);
  }

  void _elegirFormato(String formato) {
    setState(() => _formato = formato);
    _guardarPreferencias();
  }

  void _alternarLetra() {
    setState(() => _conLetra = !_conLetra);
    _guardarPreferencias();
  }

  Future<void> _alternarAviso() async {
    if (_avisar) {
      setState(() => _avisar = false);
      await _guardarPreferencias();
      return;
    }
    // Para activarlo hace falta el permiso de notificaciones
    final permitido = await _motor.permisoNotificaciones();
    if (!permitido) {
      _poner(() {
        _mensajeEsError = true;
        _mensaje = 'Sin permiso de notificaciones.\n'
            'Actívalo en los ajustes de Android para Xly';
      });
      return;
    }
    _poner(() {
      _avisar = true;
      _mensajeEsError = false;
      _mensaje = '';
    });
    await _guardarPreferencias();
  }

  // ---------- arranque ----------

  Future<void> _arrancar() async {
    final acepto = await confirmarAviso(context);
    if (!mounted) return;
    if (!acepto) {
      Navigator.of(context).pop();
      return;
    }
    _poner(() => _mensaje =
        'Preparando yt-dlp (la primera vez tarda unos segundos)...');
    try {
      await _motor.iniciar();
      final version = await _motor.version();
      _poner(() {
        _preparando = false;
        _mensaje = '';
        _versionYtDlp = version;
      });
    } catch (e) {
      _poner(() {
        _preparando = false;
        _mensajeEsError = true;
        _mensaje = 'No se pudo preparar yt-dlp:\n${resumirError(e)}';
      });
    }
  }

  Future<void> _pegar() async {
    final datos = await Clipboard.getData(Clipboard.kTextPlain);
    final texto = datos?.text?.trim();
    if (texto != null && texto.isNotEmpty) _enlace.text = texto;
  }

  // ---------- descargar ----------

  Future<void> _descargar() async {
    final texto = _enlace.text.trim();
    if (texto.isEmpty) {
      _poner(() {
        _mensajeEsError = true;
        _mensaje = 'Escribe un enlace o "artista - canción"';
      });
      return;
    }
    FocusScope.of(context).unfocus();

    // Si el aviso está activado, se pide el permiso antes de empezar
    if (_avisar) await _motor.permisoNotificaciones();
    if (!mounted) return;

    _gestor.encolar(
      texto: texto,
      formato: _formato,
      conLetra: _conLetra,
      reproductor: widget.reproductor,
    );
    _enlace.clear();
    _poner(() {
      _mensajeEsError = false;
      _mensaje = '';
    });
  }

  Future<void> _actualizarYtDlp() async {
    _poner(() {
      _mensajeEsError = false;
      _mensaje = 'Actualizando yt-dlp...';
    });
    try {
      final estado = await _motor.actualizar();
      final version = await _motor.version();
      _poner(() {
        _versionYtDlp = version;
        _mensaje = estado == 'DONE'
            ? 'yt-dlp actualizado'
            : 'yt-dlp ya estaba al día';
      });
    } catch (e) {
      _poner(() {
        _mensajeEsError = true;
        _mensaje = 'No se pudo actualizar:\n${resumirError(e)}';
      });
    }
  }

  // ---------- pantalla ----------

  Widget _botonFormato(String formato) {
    final elegido = _formato == formato;
    return Material(
      color: elegido ? colorDurazno : colorBoton,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _elegirFormato(formato),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: Text(
              formato.toUpperCase(),
              style: TextStyle(
                color: elegido ? colorFondo : colorTexto,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _botonSimultaneas(int n) {
    final elegido = _gestor.limite == n;
    return Material(
      color: elegido ? colorDurazno : colorBoton,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _gestor.establecerLimite(n),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Center(
            child: Text(
              '$n',
              style: TextStyle(
                color: elegido ? colorFondo : colorTexto,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Fila de ancho completo que se activa/desactiva al tocarla ("sí" / "no")
  Widget _filaOpcion(String nombre, bool activa, VoidCallback onTap) {
    return Material(
      color: colorBoton,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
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
    );
  }

  String? get _notaFormato => switch (_formato) {
        'ogg' => 'OGG: audio Opus, sin recodificar (buena calidad y poco peso). '
            'La portada será la de YouTube: para la portada exacta usa MP3 o FLAC',
        'flac' =>
          'FLAC pesa mucho más y no mejora la calidad: el audio de origen ya viene comprimido',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final nota = _notaFormato;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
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
                      Text('DESCARGAR',
                          style: estiloTitulo.copyWith(fontSize: 16)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _enlace,
                                enabled: !_preparando,
                                keyboardType: TextInputType.text,
                                textInputAction: TextInputAction.go,
                                style: const TextStyle(color: colorTexto),
                                onSubmitted: (_) => _descargar(),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: colorBoton,
                                  hintText: 'Enlace o artista - canción',
                                  hintStyle:
                                      const TextStyle(color: colorTextoSuave),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 14),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide.none,
                                  ),
                                  disabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(
                                        color: colorDurazno, width: 2),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            BotonPildora(
                              texto: 'Pegar',
                              onTap: _preparando ? () {} : _pegar,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(child: _botonFormato('mp3')),
                            const SizedBox(width: 8),
                            Expanded(child: _botonFormato('ogg')),
                            const SizedBox(width: 8),
                            Expanded(child: _botonFormato('flac')),
                          ],
                        ),
                        if (nota != null) ...[
                          const SizedBox(height: 6),
                          Text(nota,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: colorTextoSuave, fontSize: 13)),
                        ],
                        const SizedBox(height: 8),
                        _filaOpcion('Bajar letra', _conLetra, _alternarLetra),
                        const SizedBox(height: 8),
                        _filaOpcion('Notificaciones', _avisar, _alternarAviso),
                        const SizedBox(height: 8),
                        ListenableBuilder(
                          listenable: _gestor,
                          builder: (context, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(left: 4, bottom: 6),
                                child: Text(
                                  'Descargas a la vez: ${_gestor.limite}',
                                  style: const TextStyle(
                                      color: colorTextoSuave, fontSize: 14),
                                ),
                              ),
                              Row(
                                children: [
                                  for (var n = 1; n <= maximoSimultaneas; n++) ...[
                                    if (n > 1) const SizedBox(width: 6),
                                    Expanded(child: _botonSimultaneas(n)),
                                  ],
                                ],
                              ),
                              if (_gestor.limite > 3)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Más de 3 a la vez gasta más batería y datos, y puede '
                                    'hacer que YouTube limite las descargas',
                                    style: TextStyle(
                                        color: colorTextoSuave, fontSize: 13),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        ListenableBuilder(
                          listenable: _gestor,
                          builder: (context, _) {
                            final hay = _gestor.hayActivas;
                            return SizedBox(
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
                                onPressed: _preparando ? null : _descargar,
                                child: Text(
                                  _preparando
                                      ? 'Preparando...'
                                      : hay
                                          ? 'Agregar a la cola'
                                          : 'Descargar',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        if (_mensaje.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            _mensaje,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color:
                                  _mensajeEsError ? colorFavorito : colorAcento,
                              fontSize: 16,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        ListenableBuilder(
                          listenable: _gestor,
                          builder: (context, _) {
                            final tareas = _gestor.tareas.reversed.toList();
                            if (tareas.isEmpty) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Text(
                                  'todo bien :3\n'
                                  'Puedes salir de esta pantalla: las descargas siguen en segundo plano',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      color: colorAcento, fontSize: 16),
                                ),
                              );
                            }
                            final hayTerminadas =
                                tareas.any((t) => !t.activa);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text('DESCARGAS',
                                        style:
                                            estiloTitulo.copyWith(fontSize: 12)),
                                    const Spacer(),
                                    if (hayTerminadas)
                                      BotonPildora(
                                        texto: 'Limpiar',
                                        icono: Icons.clear_all,
                                        compacto: true,
                                        onTap: _gestor.limpiarTerminadas,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                for (final t in tareas)
                                  TarjetaTarea(
                                    // la key evita que una tarjeta herede
                                    // el estado de otra al agregar descargas
                                    key: ValueKey(t.id),
                                    tarea: t,
                                    alCancelar: () => _gestor.cancelar(t),
                                    alElegir: (o) => _gestor.elegir(t, o),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Descarga solo música que tengas derecho a guardar. '
                          'Xly no tiene como objetivo piratear música.',
                          style: TextStyle(
                              color: colorTextoSuave, fontSize: 13),
                        ),
                        const SizedBox(height: 8),
                        ListenableBuilder(
                          listenable: _gestor,
                          builder: (context, _) => Row(
                            children: [
                              BotonPildora(
                                texto: 'Actualizar yt-dlp',
                                icono: Icons.system_update,
                                compacto: true,
                                onTap: (_preparando || _gestor.hayActivas)
                                    ? () {}
                                    : _actualizarYtDlp,
                              ),
                              const SizedBox(width: 10),
                              if (_versionYtDlp.isNotEmpty)
                                Text(_versionYtDlp,
                                    style: const TextStyle(
                                        color: colorTextoSuave, fontSize: 13)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Si una descarga deja de funcionar, actualizar yt-dlp suele arreglarlo.',
                          style: TextStyle(
                              color: colorTextoSuave, fontSize: 13),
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

// Una tarea de la cola (descarga o recarga) con su avance
class TarjetaTarea extends StatelessWidget {
  const TarjetaTarea({
    super.key,
    required this.tarea,
    required this.alCancelar,
    this.alElegir,
  });

  final TareaDescarga tarea;
  final VoidCallback alCancelar;
  // Solo la pantalla Descargar lo usa (las recargas no preguntan)
  final void Function(OpcionDescarga opcion)? alElegir;

  @override
  Widget build(BuildContext context) {
    final t = tarea;
    final color = t.conError
        ? colorFavorito
        : t.estado == EstadoDescarga.lista
            ? colorAcento
            : colorTextoSuave;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
      decoration: BoxDecoration(
        color: colorBoton,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: colorTexto, fontSize: 16),
                ),
              ),
              if (t.sePuedeCancelar)
                IconButton(
                  tooltip: 'Cancelar',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, color: colorTextoSuave),
                  onPressed: alCancelar,
                )
              else
                const SizedBox(height: 40),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(t.mensaje, style: TextStyle(color: color, fontSize: 14)),
          ),
          if (t.estado == EstadoDescarga.eligiendo && alElegir != null)
            _ListaOpciones(opciones: t.opciones, alElegir: alElegir!),
          if (t.estado == EstadoDescarga.descargando) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: LinearProgressIndicator(
                value: t.progreso <= 0 ? null : t.progreso / 100,
                color: colorAcento,
                backgroundColor: colorFondo,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// Las opciones para elegir: portada, título, artista y duración
class _ListaOpciones extends StatefulWidget {
  const _ListaOpciones({required this.opciones, required this.alElegir});

  final List<OpcionDescarga> opciones;
  final void Function(OpcionDescarga opcion) alElegir;

  @override
  State<_ListaOpciones> createState() => _ListaOpcionesState();
}

class _ListaOpcionesState extends State<_ListaOpciones> {
  @override
  void initState() {
    super.initState();
    // La tarjeta queda debajo de los botones: se desliza hasta las opciones
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 300),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  String _duracion(int segundos) => segundos <= 0
      ? ''
      : '${segundos ~/ 60}:${(segundos % 60).toString().padLeft(2, '0')}';

  Widget _sinPortada() => Container(
        width: 56,
        height: 56,
        color: colorBoton,
        child: const Icon(Icons.music_note, color: colorTextoSuave),
      );

  Widget _fila(OpcionDescarga o) {
    final portada = o.portadaUrl;
    final extra = [_duracion(o.duracion), o.detalle]
        .where((x) => x.isNotEmpty)
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 6, right: 8),
      child: Material(
        color: colorFondo,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.alElegir(o),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: portada == null
                      ? _sinPortada()
                      : Image.network(
                          portada,
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          cacheHeight: 168, // no hace falta la imagen gigante
                          errorBuilder: (_, _, _) => _sinPortada(),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o.titulo,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: colorTexto, fontSize: 15)),
                      Text(o.artista,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: colorAcento, fontSize: 14)),
                      Text(extra,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: colorTextoSuave, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [for (final o in widget.opciones) _fila(o)]);
  }
}
