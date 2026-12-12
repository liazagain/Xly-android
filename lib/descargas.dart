import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

// =============================================================
//  DESCARGAR MÚSICA (yt-dlp corre dentro del teléfono)
//  Kotlin (MainActivity.kt) ejecuta yt-dlp; aquí solo se le pide
//  por el canal "xly/descargas" y se muestra el avance.
// =============================================================

const _canal = MethodChannel('xly/descargas');
const _claveAviso = 'avisoDescargasAceptado';

const textoAviso =
    'Xly es un reproductor de música. Esta función sirve para guardar música '
    'que tengas derecho a tener: tus propias canciones, contenido con licencia '
    'libre (Creative Commons), dominio público o con permiso de quien lo publicó.\n\n'
    'Xly no tiene como objetivo piratear música ni saltarse los derechos de '
    'autor, y no promueve hacerlo, igual que yt-dlp no fue hecho para eso. '
    'Descargar contenido protegido sin autorización puede ir contra los '
    'términos de YouTube y contra las leyes de tu país.\n\n'
    'Tú eres responsable de lo que descargas.';

class InfoDescarga {
  const InfoDescarga({
    required this.titulo,
    required this.canal,
    required this.duracion,
    required this.miniatura,
  });

  final String titulo;
  final String canal;
  final int duracion; // segundos
  final String? miniatura;
}

// Habla con Kotlin. Una sola instancia para toda la app.
class MotorDescargas {
  MotorDescargas._() {
    _canal.setMethodCallHandler((llamada) async {
      if (llamada.method == 'progreso') {
        final datos = Map<String, dynamic>.from(llamada.arguments as Map);
        alProgreso?.call(
          (datos['progreso'] as num).toDouble(),
          (datos['eta'] as num).toInt(),
        );
      }
    });
  }

  static final MotorDescargas instancia = MotorDescargas._();

  // La pantalla pone aquí qué hacer con el avance (porcentaje, segundos restantes)
  void Function(double progreso, int eta)? alProgreso;

  Future<void> iniciar() async {
    await _canal.invokeMethod('iniciar');
  }

  Future<InfoDescarga> info(String url) async {
    await iniciar();
    final datos = Map<String, dynamic>.from(
      await _canal.invokeMethod('info', {'url': url}) as Map,
    );
    return InfoDescarga(
      titulo: (datos['titulo'] as String?) ?? '',
      canal: (datos['canal'] as String?) ?? '',
      duracion: (datos['duracion'] as num?)?.toInt() ?? 0,
      miniatura: datos['miniatura'] as String?,
    );
  }

  Future<void> descargar({
    required String id,
    required String url,
    required String carpeta,
    required String nombre,
    required String formato,
  }) async {
    await iniciar();
    await _canal.invokeMethod('descargar', {
      'id': id,
      'url': url,
      'carpeta': carpeta,
      'nombre': nombre,
      'formato': formato,
    });
  }

  Future<void> cancelar(String id) => _canal.invokeMethod('cancelar', {'id': id});

  // "DONE" = se actualizó, "ALREADY_UP_TO_DATE" = ya estaba al día
  Future<String> actualizar() async =>
      (await _canal.invokeMethod('actualizar')) as String;

  Future<String> version() async =>
      ((await _canal.invokeMethod('version')) as String?) ?? '';
}

// =============================================================
//  AYUDAS DE TEXTO
// =============================================================

// Quita "(Official Video)", "[Lyrics]", etc.
final _ruidoTitulo = RegExp(
  r'\s*[\(\[][^\)\]]*\b(official|oficial|lyrics?|letra|v[ií]deo|audio|visuali[sz]er)\b[^\)\]]*[\)\]]',
  caseSensitive: false,
);

String limpiarTitulo(String titulo) {
  final limpio = titulo.replaceAll(_ruidoTitulo, '').trim();
  return limpio.isEmpty ? titulo.trim() : limpio;
}

// "Artista - Topic" (canales automáticos de YouTube Music) -> "Artista"
String limpiarArtista(String canal) =>
    canal.replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '').trim();

// Nombre seguro para un archivo de Android
String limpiarNombre(String nombre) {
  var n = nombre
      .replaceAll(RegExp(r'[<>:"/\\|?*%\x00-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  n = n.replaceAll(RegExp(r'^\.+|\.+$'), '').trim();
  if (n.length > 120) n = n.substring(0, 120).trim();
  return n.isEmpty ? 'cancion' : n;
}

// Muestra solo lo útil de un error de yt-dlp (suele traer mucho texto)
String resumirError(Object e) {
  var texto = e is PlatformException ? (e.message ?? e.toString()) : e.toString();
  final lineas = texto
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final conError = lineas.where((l) => l.startsWith('ERROR')).toList();
  texto = conError.isNotEmpty ? conError.last : (lineas.isEmpty ? texto : lineas.last);
  return texto.length > 300 ? '${texto.substring(0, 300)}...' : texto;
}

// =============================================================
//  LETRAS SINCRONIZADAS (LRCLIB: gratis, sin cuenta)
//  https://lrclib.net
// =============================================================

// Devuelve el texto .lrc o null si no encontró una letra que coincida
Future<String?> buscarLetraSincronizada({
  required String titulo,
  required String artista,
  required int duracion, // segundos del audio (0 = no se sabe)
}) async {
  final cliente = http.Client();
  try {
    Future<List<dynamic>> buscar(Map<String, String> consulta) async {
      final respuesta = await cliente.get(
        Uri.https('lrclib.net', '/api/search', consulta),
        headers: {
          // LRCLIB pide identificar la app
          'User-Agent': 'Xly (https://github.com/liazagain/Xly-android)',
        },
      ).timeout(const Duration(seconds: 10));
      if (respuesta.statusCode != 200) return const [];
      return jsonDecode(utf8.decode(respuesta.bodyBytes)) as List<dynamic>;
    }

    final limpio = limpiarTitulo(titulo);
    final sinArtista = artista.isEmpty || artista == 'Artista desconocido';

    var resultados = await buscar({
      'track_name': limpio,
      if (!sinArtista) 'artist_name': artista,
    });
    if (!resultados.any((r) => _tieneSincronizada(r))) {
      resultados = await buscar({'q': sinArtista ? limpio : '$artista $limpio'});
    }

    // Se elige la que dure casi lo mismo que tu archivo (±5 s),
    // para que las líneas no queden desfasadas.
    Map<String, dynamic>? mejor;
    var mejorDiferencia = 1 << 30;
    for (final r in resultados) {
      if (!_tieneSincronizada(r)) continue;
      final datos = r as Map<String, dynamic>;
      final duraLetra = (datos['duration'] as num?)?.round() ?? 0;
      final diferencia = (duracion > 0 && duraLetra > 0)
          ? (duraLetra - duracion).abs()
          : 0;
      if (duracion > 0 && duraLetra > 0 && diferencia > 5) continue;
      if (diferencia < mejorDiferencia) {
        mejor = datos;
        mejorDiferencia = diferencia;
      }
    }
    return mejor?['syncedLyrics'] as String?;
  } finally {
    cliente.close();
  }
}

bool _tieneSincronizada(dynamic r) =>
    r is Map && (r['syncedLyrics'] as String?)?.trim().isNotEmpty == true;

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
//  PANTALLA
// =============================================================

enum _Fase { preparando, libre, buscando, descargando }

class PantallaDescargar extends StatefulWidget {
  const PantallaDescargar({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaDescargar> createState() => _PantallaDescargarState();
}

class _PantallaDescargarState extends State<PantallaDescargar> {
  final _enlace = TextEditingController();
  final _motor = MotorDescargas.instancia;

  _Fase _fase = _Fase.preparando;
  InfoDescarga? _info;
  String _extension = 'm4a';
  bool _conLetra = true;
  double _progreso = 0;
  String _mensaje = '';
  bool _mensajeEsError = false;
  String? _idActual;
  String _versionYtDlp = '';

  void _poner(VoidCallback cambio) {
    if (mounted) setState(cambio);
  }

  @override
  void initState() {
    super.initState();
    _motor.alProgreso = (progreso, eta) {
      _poner(() {
        _progreso = progreso;
        _mensajeEsError = false;
        _mensaje = progreso >= 100
            ? 'Procesando audio y portada...'
            : 'Descargando ${progreso.toStringAsFixed(0)}%'
                '${eta > 0 ? ' (faltan $eta s)' : ''}';
      });
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrancar());
  }

  @override
  void dispose() {
    _motor.alProgreso = null;
    _enlace.dispose();
    super.dispose();
  }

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
        _fase = _Fase.libre;
        _mensaje = '';
        _versionYtDlp = version;
      });
    } catch (e) {
      _poner(() {
        _fase = _Fase.libre;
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

  Future<void> _buscar() async {
    final texto = _enlace.text.trim();
    final uri = Uri.tryParse(texto);
    if (uri == null || !uri.hasScheme || !uri.host.contains('.')) {
      _poner(() {
        _mensajeEsError = true;
        _mensaje = 'Pega un enlace válido (https://...)';
      });
      return;
    }
    FocusScope.of(context).unfocus();
    _poner(() {
      _fase = _Fase.buscando;
      _info = null;
      _mensajeEsError = false;
      _mensaje = 'Buscando...';
    });
    try {
      final info = await _motor.info(texto);
      _poner(() {
        _info = info;
        _fase = _Fase.libre;
        _mensaje = '';
      });
    } catch (e) {
      _poner(() {
        _fase = _Fase.libre;
        _mensajeEsError = true;
        _mensaje = 'No se pudo leer el enlace:\n${resumirError(e)}';
      });
    }
  }

  Future<void> _descargar() async {
    final info = _info;
    if (info == null) return;
    final url = _enlace.text.trim();

    final carpeta = await carpetaMusica();
    final artista = limpiarArtista(info.canal);
    final titulo = limpiarTitulo(info.titulo);
    // Si el título ya trae "Artista - Canción" se usa tal cual
    final base = limpiarNombre(
      titulo.contains(' - ') || artista.isEmpty ? titulo : '$artista - $titulo',
    );

    // Si ya existe una canción con ese nombre: "nombre (2)"
    var nombre = base;
    var numero = 2;
    while (File('${carpeta.path}/$nombre.$_extension').existsSync()) {
      nombre = '$base ($numero)';
      numero++;
    }
    final destino = '${carpeta.path}/$nombre.$_extension';
    final id = DateTime.now().millisecondsSinceEpoch.toString();

    _poner(() {
      _fase = _Fase.descargando;
      _idActual = id;
      _progreso = 0;
      _mensajeEsError = false;
      _mensaje = 'Iniciando descarga...';
    });

    var terminado = false;
    try {
      await _motor.descargar(
        id: id,
        url: url,
        carpeta: carpeta.path,
        nombre: nombre,
        formato: _extension,
      );
      if (!File(destino).existsSync()) {
        throw 'No se encontró el archivo descargado';
      }

      // Para buscar la letra se usan el título y artista que quedaron en el archivo
      final leida = (await leerEnSegundoPlano([destino])).first;
      var letraEncontrada = false;
      if (_conLetra) {
        _poner(() => _mensaje = 'Buscando letra...');
        try {
          final lrc = await buscarLetraSincronizada(
            titulo: leida.titulo,
            artista: leida.artista,
            duracion: info.duracion,
          );
          if (lrc != null) {
            await File('${sinExtension(destino)}.lrc').writeAsString(lrc);
            letraEncontrada = true;
          }
        } catch (_) {
          // La letra es opcional: si falla la red, la canción se guarda igual
        }
      }

      await widget.reproductor.agregarRuta(destino);
      terminado = true;
      _poner(() {
        _fase = _Fase.libre;
        _info = null;
        _mensajeEsError = false;
        _mensaje = 'Listo: ${leida.titulo}\n'
            '${letraEncontrada ? 'Con letra sincronizada' : (_conLetra ? 'No se encontró letra' : 'Sin letra')}'
            ' · ya está en tu biblioteca';
      });
      if (mounted) _enlace.clear();
    } on PlatformException catch (e) {
      _poner(() {
        _fase = _Fase.libre;
        _mensajeEsError = e.code != 'cancelado';
        _mensaje = e.code == 'cancelado'
            ? 'Descarga cancelada'
            : 'Falló la descarga:\n${resumirError(e)}';
      });
    } catch (e) {
      _poner(() {
        _fase = _Fase.libre;
        _mensajeEsError = true;
        _mensaje = 'Falló la descarga:\n${resumirError(e)}';
      });
    } finally {
      _idActual = null;
      _limpiarSobras(carpeta, nombre, conservar: terminado ? destino : null);
    }
  }

  // Borra archivos a medias o la miniatura suelta que dejó yt-dlp
  void _limpiarSobras(Directory carpeta, String nombre, {String? conservar}) {
    try {
      for (final f in carpeta.listSync()) {
        if (f is! File) continue;
        final archivo = f.uri.pathSegments.last;
        if (!archivo.startsWith('$nombre.')) continue;
        if (f.path == conservar) continue;
        if (conservar != null && f.path == '${sinExtension(conservar)}.lrc') {
          continue;
        }
        f.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _cancelar() async {
    final id = _idActual;
    if (id != null) await _motor.cancelar(id);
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

  @override
  Widget build(BuildContext context) {
    final ocupado = _fase == _Fase.preparando || _fase == _Fase.buscando;
    final descargando = _fase == _Fase.descargando;
    final info = _info;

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
                        TextField(
                          controller: _enlace,
                          enabled: !descargando,
                          keyboardType: TextInputType.url,
                          style: const TextStyle(color: colorTexto),
                          onSubmitted: (_) => ocupado ? null : _buscar(),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: colorBoton,
                            hintText: 'Pega aquí el enlace',
                            hintStyle:
                                const TextStyle(color: colorTextoSuave),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: IconButton(
                              tooltip: 'Pegar',
                              icon: const Icon(Icons.content_paste,
                                  color: colorTextoSuave),
                              onPressed: descargando ? null : _pegar,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: BotonPildora(
                            texto: 'Buscar',
                            icono: Icons.search,
                            onTap: (ocupado || descargando) ? () {} : _buscar,
                          ),
                        ),
                        if (info != null) ...[
                          const SizedBox(height: 16),
                          _tarjetaInfo(info),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final f in const ['m4a', 'mp3'])
                                ChoiceChip(
                                  label: Text(f == 'm4a'
                                      ? 'M4A (recomendado)'
                                      : 'MP3'),
                                  selected: _extension == f,
                                  selectedColor: colorDurazno,
                                  backgroundColor: colorBoton,
                                  labelStyle: TextStyle(
                                    color: _extension == f
                                        ? colorFondo
                                        : colorTexto,
                                  ),
                                  onSelected: descargando
                                      ? null
                                      : (_) => setState(() => _extension = f),
                                ),
                            ],
                          ),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            activeColor: colorAcento,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text(
                                'Buscar letra sincronizada (.lrc)',
                                style: TextStyle(color: colorTexto)),
                            subtitle: const Text('Se busca en lrclib.net',
                                style: TextStyle(color: colorTextoSuave)),
                            value: _conLetra,
                            onChanged: descargando
                                ? null
                                : (v) => setState(() => _conLetra = v ?? true),
                          ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: descargando
                                ? BotonPildora(
                                    texto: 'Cancelar',
                                    icono: Icons.close,
                                    color: colorFavorito,
                                    onTap: _cancelar,
                                  )
                                : BotonPildora(
                                    texto: 'Descargar',
                                    icono: Icons.download,
                                    color: colorFondo,
                                    fondo: colorDurazno,
                                    onTap: _descargar,
                                  ),
                          ),
                        ],
                        if (descargando) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                            value: _progreso <= 0 ? null : _progreso / 100,
                            color: colorAcento,
                            backgroundColor: colorBoton,
                          ),
                        ],
                        if (_mensaje.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            _mensaje,
                            style: TextStyle(
                              color: _mensajeEsError
                                  ? colorFavorito
                                  : colorAcento,
                              fontSize: 15,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'Descarga solo música que tengas derecho a guardar. '
                          'Xly no tiene como objetivo piratear música.',
                          style: TextStyle(
                              color: colorTextoSuave, fontSize: 13),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            BotonPildora(
                              texto: 'Actualizar yt-dlp',
                              icono: Icons.system_update,
                              compacto: true,
                              onTap: (ocupado || descargando)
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

  Widget _tarjetaInfo(InfoDescarga info) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorBoton,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          if (info.miniatura != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.network(
                info.miniatura!,
                width: 64,
                height: 64,
                fit: BoxFit.cover,
                errorBuilder: (context, error, pila) => const SizedBox(
                  width: 64,
                  height: 64,
                  child: Icon(Icons.music_note, color: colorTextoSuave),
                ),
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info.titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: colorTexto, fontSize: 17),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (info.canal.isNotEmpty) limpiarArtista(info.canal),
                    if (info.duracion > 0)
                      formato(Duration(seconds: info.duracion)),
                  ].join(' · '),
                  style: const TextStyle(color: colorTextoSuave, fontSize: 14),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
