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
const _claveFormato = 'descargaFormato';
const _claveLetra = 'descargaLetra';
const _claveAvisar = 'descargaAvisar';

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
    this.url,
  });

  final String titulo;
  final String canal;
  final int duracion; // segundos
  final String? miniatura;
  final String? url; // enlace exacto del video (lo da la búsqueda)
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

  // Busca en YouTube con texto libre (hasta 8 resultados)
  Future<List<InfoDescarga>> buscar(String consulta) async {
    await iniciar();
    final lista = await _canal.invokeMethod('buscar', {'consulta': consulta}) as List;
    return [
      for (final item in lista)
        () {
          final datos = Map<String, dynamic>.from(item as Map);
          return InfoDescarga(
            titulo: (datos['titulo'] as String?) ?? '',
            canal: (datos['canal'] as String?) ?? '',
            duracion: (datos['duracion'] as num?)?.toInt() ?? 0,
            miniatura: datos['miniatura'] as String?,
            url: datos['url'] as String?,
          );
        }(),
    ];
  }

  // true = hay permiso para mostrar notificaciones (lo pide si hace falta)
  Future<bool> permisoNotificaciones() async {
    try {
      return (await _canal.invokeMethod('permisoNotificaciones')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> notificar({required String titulo, required String texto}) async {
    try {
      await _canal.invokeMethod('notificar', {'titulo': titulo, 'texto': texto});
    } catch (_) {
      // el aviso es opcional
    }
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
//  BUSCAR POR TEXTO: "Artista - Canción"
// =============================================================

// "Artista - Canción" -> (artista, canción). Si no tiene guion, null.
({String artista, String cancion})? separarArtistaCancion(String texto) {
  final partes = texto.replaceAll(RegExp(r'\s[–—]\s'), ' - ').split(' - ');
  if (partes.length < 2) return null;
  final artista = partes.first.trim();
  final cancion = partes.sublist(1).join(' - ').trim();
  if (artista.isEmpty || cancion.isEmpty) return null;
  return (artista: artista, cancion: cancion);
}

// Devuelve el enlace si el texto lo es; null si es una búsqueda por nombre
Uri? comoEnlace(String texto) {
  var t = texto.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  if (!t.contains('://')) {
    final conocido = RegExp(
      r'^(www\.|m\.|music\.)?(youtube\.com|youtu\.be|soundcloud\.com|bandcamp\.com)',
      caseSensitive: false,
    );
    if (!conocido.hasMatch(t)) return null;
    t = 'https://$t';
  }
  final uri = Uri.tryParse(t);
  if (uri == null || !uri.hasScheme || !uri.host.contains('.')) return null;
  return uri;
}

// Minúsculas, sin tildes ni signos, para comparar textos
String _normalizar(String texto) {
  const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const sin = 'aaaaaeeeeiiiiooooouuuunc';
  var r = texto.toLowerCase();
  for (var i = 0; i < con.length; i++) {
    r = r.replaceAll(con[i], sin[i]);
  }
  return r.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

// Elige el resultado que más se parece a lo que se pidió.
// Prefiere los canales "Artista - Topic" (audio oficial limpio) y evita
// en vivo, covers, remixes, karaoke y videos larguísimos.
InfoDescarga elegirResultado(
  List<InfoDescarga> resultados, {
  required String consulta,
  String? artista,
  String? cancion,
}) {
  final nConsulta = _normalizar(consulta);
  final nArtista = _normalizar(artista ?? '');
  final nCancion = _normalizar(cancion ?? '');
  const evitar = [
    'live', 'en vivo', 'cover', 'karaoke', 'instrumental', 'remix',
    'reaction', 'sped up', 'slowed', 'nightcore', 'tutorial', 'lesson',
    '8d', 'reverb', 'mashup',
  ];

  var mejor = resultados.first;
  var mejorPuntaje = -1 << 30;
  for (var i = 0; i < resultados.length; i++) {
    final r = resultados[i];
    final titulo = _normalizar(r.titulo);
    final canal = _normalizar(r.canal);
    var puntos = -2 * i; // YouTube ya los ordena por relevancia

    if (canal.endsWith(' topic') || canal == 'topic') puntos += 40;
    if (nCancion.isNotEmpty && nArtista.isNotEmpty) {
      if (titulo.contains(nCancion)) puntos += 30;
      if (titulo.contains(nArtista) || canal.contains(nArtista)) puntos += 25;
    } else {
      for (final palabra in nConsulta.split(' ')) {
        if (palabra.length > 1 && (titulo.contains(palabra) || canal.contains(palabra))) {
          puntos += 6;
        }
      }
    }
    if (RegExp(r'\b(official audio|audio oficial)\b').hasMatch(titulo)) puntos += 8;
    for (final mala in evitar) {
      if (RegExp('\\b$mala\\b').hasMatch(titulo) && !nConsulta.contains(mala)) {
        puntos -= 35;
      }
    }
    if (r.duracion > 900) puntos -= 40; // recopilaciones y mezclas
    if (r.duracion > 0 && r.duracion < 30) puntos -= 30;

    if (puntos > mejorPuntaje) {
      mejorPuntaje = puntos;
      mejor = r;
    }
  }
  return mejor;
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
  String _formato = 'mp3'; // mp3, ogg o flac
  bool _conLetra = true;
  bool _avisar = true;
  double _progreso = 0;
  String _mensaje = '';
  String _etiqueta = ''; // "Artista - Título" de lo que se está bajando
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
        final avance = progreso >= 100
            ? 'Procesando audio y portada...'
            : 'Descargando ${progreso.toStringAsFixed(0)}%'
                '${eta > 0 ? ' (faltan $eta s)' : ''}';
        _mensaje = _etiqueta.isEmpty ? avance : '$avance\n$_etiqueta';
      });
    };
    _cargarPreferencias();
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrancar());
  }

  @override
  void dispose() {
    _motor.alProgreso = null;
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
      _avisar = prefs.getBool(_claveAvisar) ?? true;
    });
  }

  Future<void> _guardarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_claveFormato, _formato);
    await prefs.setBool(_claveLetra, _conLetra);
    await prefs.setBool(_claveAvisar, _avisar);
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

  // ---------- descargar ----------

  void _error(String texto) {
    _poner(() {
      _fase = _Fase.libre;
      _mensajeEsError = true;
      _mensaje = texto;
    });
  }

  // Busca "Artista - Canción" en YouTube y elige el mejor resultado
  Future<InfoDescarga> _buscarMejor(
    String texto,
    ({String artista, String cancion})? partes,
  ) async {
    final consulta = partes != null ? '${partes.artista} ${partes.cancion}' : texto;
    final resultados = await _motor.buscar(consulta);
    if (resultados.isEmpty) throw 'No encontré resultados para "$texto"';
    return elegirResultado(
      resultados,
      consulta: consulta,
      artista: partes?.artista,
      cancion: partes?.cancion,
    );
  }

  Future<void> _descargar() async {
    final texto = _enlace.text.trim();
    if (texto.isEmpty) {
      _error('Escribe un enlace o "artista - canción"');
      return;
    }
    FocusScope.of(context).unfocus();

    final enlace = comoEnlace(texto);
    final partes = enlace == null ? separarArtistaCancion(texto) : null;

    _poner(() {
      _fase = _Fase.buscando;
      _progreso = 0;
      _etiqueta = '';
      _mensajeEsError = false;
      _mensaje = enlace != null ? 'Leyendo enlace...' : 'Buscando "$texto"...';
    });

    // Si el aviso está activado, se pide el permiso antes de empezar
    if (_avisar) await _motor.permisoNotificaciones();

    final InfoDescarga info;
    try {
      info = enlace != null
          ? await _motor.info(enlace.toString())
          : await _buscarMejor(texto, partes);
    } catch (e) {
      _error(enlace != null
          ? 'No se pudo leer el enlace:\n${resumirError(e)}'
          : 'No se pudo buscar:\n${resumirError(e)}');
      return;
    }
    final url = info.url ?? enlace?.toString();
    if (url == null) {
      _error('No se encontró el enlace de la canción');
      return;
    }

    final carpeta = await carpetaMusica();
    final artista = limpiarArtista(info.canal);
    final titulo = limpiarTitulo(info.titulo);
    // Si lo escribiste como "Artista - Canción", el archivo se llama así.
    // Si no, se usa el título del video (con el artista delante si falta).
    final base = limpiarNombre(
      partes != null
          ? '${partes.artista} - ${partes.cancion}'
          : (titulo.contains(' - ') || artista.isEmpty
              ? titulo
              : '$artista - $titulo'),
    );

    // Si ya existe una canción con ese nombre (en cualquier formato): "nombre (2)"
    bool existe(String n) => [...extensionesAudio, 'opus', 'webm']
        .any((e) => File('${carpeta.path}/$n.$e').existsSync());
    var nombre = base;
    var numero = 2;
    while (existe(nombre)) {
      nombre = '$base ($numero)';
      numero++;
    }

    // OGG = Opus dentro de un contenedor Ogg: yt-dlp lo baja como .opus
    // (sin recodificar) y aquí se renombra a .ogg
    final formatoYtDlp = _formato == 'ogg' ? 'opus' : _formato;
    final destino = '${carpeta.path}/$nombre.$_formato';
    final id = DateTime.now().millisecondsSinceEpoch.toString();

    _poner(() {
      _fase = _Fase.descargando;
      _idActual = id;
      _progreso = 0;
      _etiqueta = info.titulo;
      _mensajeEsError = false;
      _mensaje = 'Iniciando descarga...\n${info.titulo}';
    });

    var terminado = false;
    try {
      await _motor.descargar(
        id: id,
        url: url,
        carpeta: carpeta.path,
        nombre: nombre,
        formato: formatoYtDlp,
      );
      if (_formato == 'ogg') {
        final opus = File('${carpeta.path}/$nombre.opus');
        if (opus.existsSync()) await opus.rename(destino);
      }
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
        _etiqueta = '';
        _mensajeEsError = false;
        _mensaje = 'Listo: ${leida.titulo}\n'
            '${letraEncontrada ? 'Con letra sincronizada' : (_conLetra ? 'No se encontró letra' : 'Sin letra')}'
            ' · ya está en tu biblioteca';
      });
      if (mounted) _enlace.clear();
      if (_avisar) {
        final conArtista = leida.artista.isNotEmpty && leida.artista != 'Artista desconocido';
        _motor.notificar(
          titulo: 'Descarga lista',
          texto: conArtista ? '${leida.artista} - ${leida.titulo}' : leida.titulo,
        );
      }
    } on PlatformException catch (e) {
      final cancelada = e.code == 'cancelado';
      _poner(() {
        _fase = _Fase.libre;
        _etiqueta = '';
        _mensajeEsError = !cancelada;
        _mensaje = cancelada
            ? 'Descarga cancelada'
            : 'Falló la descarga:\n${resumirError(e)}';
      });
      if (_avisar && !cancelada) {
        _motor.notificar(titulo: 'Falló la descarga', texto: info.titulo);
      }
    } catch (e) {
      _poner(() {
        _fase = _Fase.libre;
        _etiqueta = '';
        _mensajeEsError = true;
        _mensaje = 'Falló la descarga:\n${resumirError(e)}';
      });
      if (_avisar) {
        _motor.notificar(titulo: 'Falló la descarga', texto: info.titulo);
      }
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

  // ---------- pantalla ----------

  Widget _botonFormato(String formato, bool bloqueado) {
    final elegido = _formato == formato;
    return Material(
      color: elegido ? colorDurazno : colorBoton,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: bloqueado ? null : () => _elegirFormato(formato),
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

  // Fila de ancho completo que se activa/desactiva al tocarla ("sí" / "no")
  Widget _filaOpcion(String nombre, bool activa, VoidCallback onTap, bool bloqueado) {
    return Material(
      color: colorBoton,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: bloqueado ? null : onTap,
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
        'ogg' => 'OGG: audio Opus, sin recodificar (buena calidad y poco peso)',
        'flac' =>
          'FLAC pesa mucho más y no mejora la calidad: el audio de origen ya viene comprimido',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final ocupado = _fase == _Fase.preparando || _fase == _Fase.buscando;
    final descargando = _fase == _Fase.descargando;
    final trabajando = ocupado || descargando;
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
                                enabled: !trabajando,
                                keyboardType: TextInputType.text,
                                textInputAction: TextInputAction.go,
                                style: const TextStyle(color: colorTexto),
                                onSubmitted: (_) => trabajando ? null : _descargar(),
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
                              onTap: trabajando ? () {} : _pegar,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(child: _botonFormato('mp3', descargando)),
                            const SizedBox(width: 8),
                            Expanded(child: _botonFormato('ogg', descargando)),
                            const SizedBox(width: 8),
                            Expanded(child: _botonFormato('flac', descargando)),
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
                        _filaOpcion('Bajar letra', _conLetra, _alternarLetra, descargando),
                        const SizedBox(height: 8),
                        _filaOpcion('Avisar al terminar', _avisar, _alternarAviso, descargando),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 52,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor:
                                  descargando ? colorBoton : colorDurazno,
                              foregroundColor:
                                  descargando ? colorFavorito : colorFondo,
                              disabledBackgroundColor: colorBoton,
                              disabledForegroundColor: colorTextoSuave,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: ocupado
                                ? null
                                : (descargando ? _cancelar : _descargar),
                            child: Text(
                              _fase == _Fase.preparando
                                  ? 'Preparando...'
                                  : _fase == _Fase.buscando
                                      ? 'Buscando...'
                                      : descargando
                                          ? 'Cancelar'
                                          : 'Descargar',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        if (descargando) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                            value: _progreso <= 0 ? null : _progreso / 100,
                            color: colorAcento,
                            backgroundColor: colorBoton,
                          ),
                        ],
                        const SizedBox(height: 28),
                        Text(
                          _mensaje.isEmpty ? 'todo bien :3' : _mensaje,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _mensajeEsError ? colorFavorito : colorAcento,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 32),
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
                              onTap: trabajando ? () {} : _actualizarYtDlp,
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
}
