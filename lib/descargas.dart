import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coincidencia.dart';
import 'gestor_descargas.dart';
import 'importar_playlist.dart';
import 'main.dart';
import 'motor_descargas.dart';
import 'playlists_externas.dart';
import 'revisar_dudosas.dart';
import 'elegir_musica.dart';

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
      title: Text('Antes de descargar',
          style: TextStyle(color: colorTexto)),
      content: SingleChildScrollView(
        child: Text(textoAviso, style: TextStyle(color: colorTextoSuave)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogo, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogo, true),
          child: Text('Entiendo', style: TextStyle(color: colorAcento)),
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
      title: Text('Notificaciones de descargas',
          style: TextStyle(color: colorTexto)),
      subtitle: _problema.isEmpty
          ? null
          : Text(_problema, style: const TextStyle(color: colorFavorito)),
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
      title: Text('Elegir antes de descargar',
          style: TextStyle(color: colorTexto)),
      subtitle: Text('Muestra hasta 3 resultados',
          style: TextStyle(color: colorTextoSuave)),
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
  bool _importando = false; // leyendo una playlist (antes de empezar a bajar)
  bool _preguntando = false; // ya hay un aviso de dudosas en pantalla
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
    _enlace.addListener(_alCambiarTexto);
    _gestor.addListener(_revisarAvisos);
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrancar());
  }

  @override
  void dispose() {
    _gestor.removeListener(_revisarAvisos);
    _enlace.dispose();
    super.dispose();
  }

  // El botón cambia a "Importar playlist" cuando se pega un enlace de playlist
  void _alCambiarTexto() {
    if (mounted) setState(() {});
  }

  // Cuando termina una importación con canciones dudosas, se pregunta si se
  // revisan ahora (una sola vez por importación)
  void _revisarAvisos() {
    if (!mounted || _preguntando) return;
    final imp = _gestor.importaciones
        .where((i) => i.terminada && !i.cancelada && !i.preguntadaDudosas && i.dudosas > 0)
        .firstOrNull;
    if (imp == null) return;
    imp.preguntadaDudosas = true;
    _preguntando = true;
    unawaited(_preguntarDudosas(imp));
  }

  Future<void> _preguntarDudosas(Importacion imp) async {
    final revisar = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('Importación terminada',
            style: TextStyle(color: colorTexto)),
        content: Text(
          '"${imp.nombre}": ${imp.enPlaylist} de ${imp.total} canciones.\n\n'
          '${imp.dudosas == 1 ? '1 quedó marcada como dudosa' : '${imp.dudosas} quedaron marcadas como dudosas'}: '
          'no estoy seguro de que sea la versión correcta. '
          '¿Las revisamos ahora? Para cada una te muestro 3 opciones.',
          style: TextStyle(color: colorTextoSuave),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Luego'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: Text('Revisar', style: TextStyle(color: colorAcento)),
          ),
        ],
      ),
    );
    _preguntando = false;
    if (revisar == true && mounted) _abrirDudosas();
  }

  void _abrirDudosas() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PantallaDudosas()),
    );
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
        _mensaje = 'Escribe un enlace, una playlist o "artista - canción"';
      });
      return;
    }
    FocusScope.of(context).unfocus();

    // Si el aviso está activado, se pide el permiso antes de empezar
    if (_avisar) await _motor.permisoNotificaciones();
    if (!mounted) return;

    // Enlace de playlist o álbum (Spotify / YouTube Music): se importa completa
    final enlacePlaylist = reconocerEnlacePlaylist(texto);
    if (enlacePlaylist != null) {
      await _importar(enlacePlaylist);
      return;
    }

    // ¿Lo escrito es una canción que ya tienes?
    final permitidas = <String>{};
    final ya = _parecidas(texto).firstOrNull;
    if (ya != null && ya.porcentaje >= umbralRepetida) {
      final eleccion = await _preguntarSiRecargar(ya);
      if (!mounted || eleccion == null) return;
      if (eleccion) {
        _gestor.encolarRecarga(
          opciones: OpcionesRecarga(
            canciones: [ya.cancion],
            letra: _conLetra,
            portada: true,
            datos: true,
            audio: true,
            reemplazarLetrasManuales: false,
          ),
          reproductor: widget.reproductor,
        );
        _enlace.clear();
        return;
      }
      permitidas.add(ya.cancion.ruta);
    }

    _gestor.encolar(
      texto: texto,
      formato: _formato,
      conLetra: _conLetra,
      reproductor: widget.reproductor,
      permitidas: permitidas,
    );
    _enlace.clear();
    _poner(() {
      _mensajeEsError = false;
      _mensaje = '';
    });
  }

  // Canciones de la biblioteca que se parecen a lo escrito (no a un enlace)
  List<({Cancion cancion, int porcentaje})> _parecidas(String texto) =>
      texto.contains('://') || reconocerEnlacePlaylist(texto.trim()) != null
          ? const []
          : widget.reproductor.parecidasATexto(texto.trim());

  // true = recargar la mía, false = es otra, null = cancelar
  Future<bool?> _preguntarSiRecargar(
      ({Cancion cancion, int porcentaje}) ya) {
    return showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('Ya la tienes (${ya.porcentaje}%)',
            style: TextStyle(color: colorTexto)),
        content: Text(
          '${ya.cancion.artista} - ${ya.cancion.titulo}\n\n'
          'Recargarla vuelve a bajar el audio, la portada y los datos. '
          'Sigue en tus favoritas y playlists.',
          style: TextStyle(color: colorTextoSuave),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Es otra, descargar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: const Text('Recargar'),
          ),
        ],
      ),
    );
  }

  // ---------- importar una playlist ----------

  Future<void> _importar(EnlacePlaylist enlace) async {
    _poner(() {
      _importando = true;
      _mensajeEsError = false;
      _mensaje = 'Leyendo la playlist de ${enlace.fuente.nombre}...';
    });
    final PlaylistExterna lista;
    try {
      lista = await leerPlaylistExterna(enlace);
    } catch (e) {
      _poner(() {
        _importando = false;
        _mensajeEsError = true;
        _mensaje = e is ErrorPlaylist
            ? e.mensaje
            : 'No se pudo leer la playlist:\n${resumirError(e)}';
      });
      return;
    }
    if (!mounted) return;
    _poner(() {
      _importando = false;
      _mensaje = '';
    });

    // Cuántas ya están en la biblioteca o vienen repetidas en la propia lista
    final revisadas = _gestor.revisarLista(widget.reproductor, lista);
    final yaEstan = revisadas.where((e) => e.existente != null).length;
    final repetidas = revisadas.where((e) => e.repetida).length;
    final porBajar = lista.pistas.length - yaEstan - repetidas;

    final acepta = await preguntar(
      context,
      titulo: 'Importar "${lista.nombre}"',
      texto: '${textoCanciones(lista.pistas.length)}. Se bajan $porBajar.'
          '${yaEstan > 0 ? '\n$yaEstan ya las tienes.' : ''}'
          '${repetidas > 0 ? '\n$repetidas repetidas se omiten.' : ''}'
          '${lista.truncada ? '\nSpotify solo deja leer las primeras 100.' : ''}',
      si: 'Importar',
    );
    if (!acepta || !mounted) return;

    _gestor.importarPlaylist(
      lista: lista,
      formato: _formato,
      conLetra: _conLetra,
      reproductor: widget.reproductor,
    );
    _enlace.clear();
  }

  Future<void> _decidirImportacion(
      Importacion imp, DecisionImportacion decision) async {
    if (decision == DecisionImportacion.borrarTodo) {
      final seguro = await preguntar(
        context,
        titulo: '¿Borrar "${imp.nombre}" y sus canciones?',
        texto: 'Se borran la playlist y las ${imp.descargadas.length} canciones '
            'que bajó. Las que ya tenías no se tocan.',
        si: 'Borrar',
        colorSi: colorFavorito,
      );
      if (!seguro) return;
    }
    await _gestor.resolverImportacion(imp, decision);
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
        'ogg' => 'La portada será la de YouTube',
        'flac' => 'Pesa más y no mejora la calidad',
        _ => null,
      };

  // Música que ya está en el teléfono
  List<Widget> _desdeElTelefono() {
    final r = widget.reproductor;
    Widget fila(IconData icono, String titulo, String detalle,
            VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: colorBoton,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(icono, color: colorAcento),
              title: Text(titulo, style: TextStyle(color: colorTexto)),
              subtitle:
                  Text(detalle, style: TextStyle(color: colorTextoSuave)),
              onTap: onTap,
            ),
          ),
        );
    return [
      fila(Icons.checklist, 'Música de mi teléfono', 'Elige varias, o todas',
          () {
        if (r.leyendoArchivos) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PantallaElegirMusica(reproductor: r),
        ));
      }),
      fila(Icons.folder_open, 'Buscar archivos', 'También letras .lrc', () {
        if (!r.leyendoArchivos) r.agregarCanciones();
      }),
      const SizedBox(height: 8),
      Text('DESCARGAR', style: estiloTitulo.copyWith(fontSize: 12)),
      const SizedBox(height: 8),
    ];
  }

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
                        icon: Icon(Icons.arrow_back_ios_new,
                            color: colorTexto),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Text('AÑADIR',
                          style: estiloTitulo.copyWith(fontSize: 16)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        ..._desdeElTelefono(),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _enlace,
                                enabled: !_preparando,
                                keyboardType: TextInputType.text,
                                textInputAction: TextInputAction.go,
                                style: TextStyle(color: colorTexto),
                                onSubmitted: (_) => _descargar(),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: colorBoton,
                                  hintText: 'Enlace, playlist o artista - canción',
                                  hintStyle:
                                      TextStyle(color: colorTextoSuave),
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
                                    borderSide: BorderSide(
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
                        // Mientras escribes: lo que ya tienes en tu biblioteca
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _enlace,
                          builder: (context, valor, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final e in _parecidas(valor.text))
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    'Ya la tienes (${e.porcentaje}%): '
                                    '${e.cancion.artista} - ${e.cancion.titulo}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: e.porcentaje >= umbralRepetida
                                          ? colorDurazno
                                          : colorTextoSuave,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                            ],
                          ),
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
                              style: TextStyle(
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
                                  style: TextStyle(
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
                                Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Más de 3 gasta más y YouTube puede limitarte',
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
                                onPressed: (_preparando || _importando)
                                    ? null
                                    : _descargar,
                                child: Text(
                                  _preparando
                                      ? 'Preparando...'
                                      : _importando
                                          ? 'Leyendo playlist...'
                                          : reconocerEnlacePlaylist(_enlace.text) != null
                                              ? 'Importar playlist'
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
                          builder: (context, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final imp in _gestor.importaciones)
                                TarjetaImportacion(
                                  imp: imp,
                                  alCancelar: () => _gestor.cancelarImportacion(imp),
                                  alCerrar: () => _gestor.cerrarImportacion(imp),
                                  alDecidir: (d) => _decidirImportacion(imp, d),
                                  alRevisar: _abrirDudosas,
                                ),
                              if (_gestor.dudosas.isNotEmpty)
                                AvisoDudosas(
                                  cuantas: _gestor.dudosas.length,
                                  alRevisar: _abrirDudosas,
                                ),
                            ],
                          ),
                        ),
                        ListenableBuilder(
                          listenable: _gestor,
                          builder: (context, _) {
                            // Las canciones de una playlist importada no se listan
                            // una por una: se resumen en la tarjeta de la importación
                            final tareas = _gestor.tareas
                                .where((t) => t.importacion == null)
                                .toList()
                                .reversed
                                .toList();
                            if (tareas.isEmpty) {
                              if (_gestor.importaciones.isNotEmpty ||
                                  _gestor.dudosas.isNotEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Text(
                                  'todo bien :3\n'
                                  'Puedes salir, siguen bajando',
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
                                    alRecargar: () =>
                                        _gestor.recargarParecida(t),
                                    alSerOtra: () => _gestor.esOtra(t),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Descarga solo música que tengas derecho a guardar.',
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
                                    style: TextStyle(
                                        color: colorTextoSuave, fontSize: 13)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Si algo falla, actualiza yt-dlp.',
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
    this.alRecargar,
    this.alSerOtra,
  });

  final TareaDescarga tarea;
  final VoidCallback? alRecargar; // ya tienes una parecida
  final VoidCallback? alSerOtra;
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
                  style: TextStyle(color: colorTexto, fontSize: 16),
                ),
              ),
              if (t.sePuedeCancelar)
                IconButton(
                  tooltip: 'Cancelar',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, color: colorTextoSuave),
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
          if (t.estado == EstadoDescarga.eligiendo && t.parecida != null)
            Wrap(
              children: [
                TextButton(
                    onPressed: alRecargar,
                    child: const Text('Recargar la mía')),
                TextButton(
                    onPressed: alSerOtra,
                    child: const Text('Es otra, descargar')),
              ],
            )
          else if (t.estado == EstadoDescarga.eligiendo && alElegir != null)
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
        child: Icon(Icons.music_note, color: colorTextoSuave),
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
                          style: TextStyle(
                              color: colorTexto, fontSize: 15)),
                      Text(o.artista,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: colorAcento, fontSize: 14)),
                      Text(extra,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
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

// Una playlist importada: avance global, resultado y qué hacer si se canceló
class TarjetaImportacion extends StatelessWidget {
  const TarjetaImportacion({
    super.key,
    required this.imp,
    required this.alCancelar,
    required this.alCerrar,
    required this.alDecidir,
    required this.alRevisar,
  });

  final Importacion imp;
  final VoidCallback alCancelar;
  final VoidCallback alCerrar;
  final void Function(DecisionImportacion) alDecidir;
  final VoidCallback alRevisar;

  @override
  Widget build(BuildContext context) {
    final activa = !imp.terminada;
    final esperaDecision = imp.terminada && imp.cancelada && !imp.decidida;

    final String estado;
    if (activa && imp.cancelada) {
      estado = 'Cancelando...';
    } else if (activa) {
      estado = 'Importando de ${imp.fuente.nombre}: ${imp.avanzadas} de ${imp.total}';
    } else if (imp.cancelada) {
      estado = 'Importación cancelada: se bajaron ${imp.listas} de ${imp.total}';
    } else {
      estado = 'Listo: ${imp.enPlaylist} de ${imp.total} canciones en la playlist';
    }

    final resumen = [
      if (imp.listas > 0) '${imp.listas} bajadas',
      if (imp.yaEstaban > 0) '${imp.yaEstaban} ya estaban',
      if (imp.repetidas > 0) '${imp.repetidas} repetidas',
      if (imp.dudosas > 0) '${imp.dudosas} dudosas',
      if (imp.falladas > 0) '${imp.falladas} fallaron',
    ].join(' · ');

    final fallidas = imp.tareas.where((t) => t.conError).toList();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 12),
      decoration: BoxDecoration(
        color: colorBoton,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: activa ? colorDurazno : colorFondo, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.queue_music, color: colorDurazno),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  imp.nombre,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: colorTexto, fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
              if (activa && !imp.cancelada)
                IconButton(
                  tooltip: 'Cancelar importación',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, color: colorTextoSuave),
                  onPressed: alCancelar,
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 2),
            child: Text(estado,
                style: TextStyle(color: colorAcento, fontSize: 15)),
          ),
          if (activa) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: LinearProgressIndicator(
                value: imp.avance,
                color: colorAcento,
                backgroundColor: colorFondo,
              ),
            ),
          ],
          if (resumen.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 6),
              child: Text(resumen,
                  style: TextStyle(color: colorTextoSuave, fontSize: 14)),
            ),
          for (final t in fallidas.take(4))
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 4),
              child: Text(
                'No se pudo: ${t.titulo}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: colorFavorito, fontSize: 13),
              ),
            ),
          if (fallidas.length > 4)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 4),
              child: Text('...y ${fallidas.length - 4} más',
                  style: const TextStyle(color: colorFavorito, fontSize: 13)),
            ),
          if (esperaDecision) ...[
            const SizedBox(height: 10),
            Padding(
              padding: EdgeInsets.only(right: 8, bottom: 8),
              child: Text(
                '¿Qué hacemos con lo que alcanzó a bajarse?',
                style: TextStyle(color: colorTexto, fontSize: 15),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                BotonPildora(
                  texto: 'Dejar la playlist',
                  compacto: true,
                  fondo: colorFondo,
                  onTap: () => alDecidir(DecisionImportacion.dejar),
                ),
                BotonPildora(
                  texto: 'Borrar la playlist',
                  compacto: true,
                  fondo: colorFondo,
                  onTap: () => alDecidir(DecisionImportacion.borrarPlaylist),
                ),
                BotonPildora(
                  texto: 'Borrar playlist y canciones',
                  compacto: true,
                  fondo: colorFondo,
                  color: colorFavorito,
                  onTap: () => alDecidir(DecisionImportacion.borrarTodo),
                ),
              ],
            ),
          ],
          if (imp.terminada && !imp.cancelada && imp.dudosas > 0) ...[
            const SizedBox(height: 10),
            BotonPildora(
              texto: 'Revisar ${imp.dudosas} dudosas',
              compacto: true,
              fondo: colorFondo,
              color: colorDurazno,
              onTap: alRevisar,
            ),
          ],
          if (imp.terminada && !esperaDecision) ...[
            const SizedBox(height: 10),
            BotonPildora(
              texto: 'Cerrar',
              compacto: true,
              fondo: colorFondo,
              onTap: alCerrar,
            ),
          ],
        ],
      ),
    );
  }
}

// Aviso fijo: hay canciones que conviene revisar
class AvisoDudosas extends StatelessWidget {
  const AvisoDudosas({super.key, required this.cuantas, required this.alRevisar});

  final int cuantas;
  final VoidCallback alRevisar;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: colorBoton,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.help_outline, color: colorDurazno),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              cuantas == 1
                  ? '1 canción dudosa: no estoy seguro de que sea la versión correcta'
                  : '$cuantas canciones dudosas: no estoy seguro de que sean las versiones correctas',
              style: TextStyle(color: colorTexto, fontSize: 14),
            ),
          ),
          const SizedBox(width: 8),
          BotonPildora(texto: 'Revisar', compacto: true, fondo: colorFondo, onTap: alRevisar),
        ],
      ),
    );
  }
}
