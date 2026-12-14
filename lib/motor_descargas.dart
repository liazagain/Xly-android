import 'package:flutter/services.dart';

import 'busqueda.dart';

// =============================================================
//  MOTOR DE DESCARGAS (yt-dlp corre dentro del teléfono)
//  Kotlin (MainActivity.kt) ejecuta yt-dlp; aquí solo se le pide
//  por el canal "xly/descargas" y se recibe el avance.
// =============================================================

const _canal = MethodChannel('xly/descargas');

InfoDescarga _aInfo(Map<String, dynamic> datos) => InfoDescarga(
      titulo: (datos['titulo'] as String?) ?? '',
      canal: (datos['canal'] as String?) ?? '',
      duracion: (datos['duracion'] as num?)?.toInt() ?? 0,
      miniatura: datos['miniatura'] as String?,
      url: datos['url'] as String?,
      verificado: datos['verificado'] == true,
    );

// Habla con Kotlin. Una sola instancia para toda la app.
class MotorDescargas {
  MotorDescargas._() {
    _canal.setMethodCallHandler((llamada) async {
      if (llamada.method == 'progreso') {
        final datos = Map<String, dynamic>.from(llamada.arguments as Map);
        _avances[datos['id'] as String?]?.call(
          (datos['progreso'] as num).toDouble(),
          (datos['eta'] as num).toInt(),
        );
      }
    });
  }

  static final MotorDescargas instancia = MotorDescargas._();

  // Varias descargas pueden correr a la vez: cada una escucha su avance por id
  // (porcentaje, segundos restantes)
  final Map<String, void Function(double progreso, int eta)> _avances = {};

  void escucharProgreso(String id, void Function(double progreso, int eta) alAvanzar) {
    _avances[id] = alAvanzar;
  }

  void olvidarProgreso(String id) => _avances.remove(id);

  Future<void> iniciar() async {
    await _canal.invokeMethod('iniciar');
  }

  Future<InfoDescarga> info(String url) async {
    await iniciar();
    final datos = Map<String, dynamic>.from(
      await _canal.invokeMethod('info', {'url': url}) as Map,
    );
    return _aInfo(datos);
  }

  // Busca en YouTube con texto libre (hasta [cantidad] resultados)
  Future<List<InfoDescarga>> buscar(String consulta, {int cantidad = 10}) async {
    await iniciar();
    final lista = await _canal.invokeMethod(
      'buscar',
      {'consulta': consulta, 'cantidad': cantidad},
    ) as List;
    return [
      for (final item in lista) _aInfo(Map<String, dynamic>.from(item as Map)),
    ];
  }

  // Lee una playlist de YouTube / YouTube Music: {nombre, entradas: [{titulo,
  // canal, duracion, url}]}. No descarga nada.
  Future<Map<String, dynamic>> playlist(String url) async {
    await iniciar();
    final datos = await _canal.invokeMethod('playlist', {'url': url}) as Map;
    return {
      'nombre': datos['nombre'],
      'entradas': [
        for (final e in (datos['entradas'] as List))
          Map<String, dynamic>.from(e as Map),
      ],
    };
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

  // ---------- segundo plano ----------
  // Un servicio en primer plano mantiene vivas las descargas aunque salgas de
  // la app o apagues la pantalla. Android obliga a que tenga una notificación:
  // con [avisar] en false es una mínima y silenciosa (sin avance ni sonido).

  Future<void> servicioIniciar({
    required String titulo,
    required String texto,
    required int progreso, // 0 a 100, -1 = sin porcentaje
    required bool avisar,
  }) async {
    try {
      await _canal.invokeMethod('servicioIniciar', {
        'titulo': titulo,
        'texto': texto,
        'progreso': progreso,
        'avisar': avisar,
      });
    } catch (_) {
      // sin servicio la descarga igual corre mientras la app esté abierta
    }
  }

  Future<void> servicioActualizar({
    required String titulo,
    required String texto,
    required int progreso,
    required bool avisar,
  }) async {
    try {
      await _canal.invokeMethod('servicioActualizar', {
        'titulo': titulo,
        'texto': texto,
        'progreso': progreso,
        'avisar': avisar,
      });
    } catch (_) {}
  }

  Future<void> servicioDetener() async {
    try {
      await _canal.invokeMethod('servicioDetener');
    } catch (_) {}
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
