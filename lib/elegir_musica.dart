import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'buscador.dart';
import 'coincidencia.dart';
import 'consulta.dart';
import 'main.dart';
import 'repetidas.dart';
import 'texto_etiquetas.dart';

// =============================================================
//  AGREGAR VARIAS CANCIONES DEL TELÉFONO
//  Muestra la música instalada con casillas para marcar varias o
//  todas. El lado Android está en SelectorMusica.kt.
// =============================================================

const canalTelefono = MethodChannel('xly/telefono');

class AudioTelefono {
  const AudioTelefono({
    required this.id,
    required this.nombre,
    required this.titulo,
    required this.artista,
    required this.tamano,
    this.duracion = 0,
  });

  final int id;
  final String nombre; // nombre del archivo, con extensión
  final String titulo;
  final String artista;
  final int tamano;
  final int duracion; // segundos
}

// Algo que se parece a una canción del teléfono: otra de Xly o del teléfono
typedef _Parecida = ({Cancion? enXly, int? audio, int porcentaje});

// Pregunta cómo agregar (el botón + de la biblioteca)
Future<void> mostrarAgregar(BuildContext context, Reproductor r) async {
  if (r.leyendoArchivos) return;
  final opcion = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: colorFondo,
    builder: (hoja) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.checklist, color: colorAcento),
            title: Text('Elegir varias de mi teléfono',
                style: TextStyle(color: colorTexto)),
            subtitle: Text('Marca las que quieras, o todas',
                style: TextStyle(color: colorTextoSuave)),
            onTap: () => Navigator.pop(hoja, 'telefono'),
          ),
          ListTile(
            leading: Icon(Icons.folder_open, color: colorAcento),
            title: Text('Buscar archivos',
                style: TextStyle(color: colorTexto)),
            subtitle: Text(
                'También letras .lrc. Mantén pulsado para marcar varios',
                style: TextStyle(color: colorTextoSuave)),
            onTap: () => Navigator.pop(hoja, 'archivos'),
          ),
        ],
      ),
    ),
  );
  if (opcion == 'archivos') {
    await r.agregarCanciones();
  } else if (opcion == 'telefono' && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PantallaElegirMusica(reproductor: r)),
    );
  }
}

class PantallaElegirMusica extends StatefulWidget {
  const PantallaElegirMusica({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaElegirMusica> createState() => _PantallaElegirMusicaState();
}

class _PantallaElegirMusicaState extends State<PantallaElegirMusica> {
  List<AudioTelefono>? _todas; // null = todavía cargando
  Set<int> _yaEstan = {};
  final _marcadas = <int>{};
  final _busqueda = ControladorBusqueda();
  String? _error;

  // Para no tener repetidas
  final Map<int, List<_Parecida>> _parecidas = {};
  final Map<int, Set<String>> _reemplaza = {}; // audio -> canciones de Xly
  final Map<int, Set<String>> _distintasXly = {};
  final Set<(int, int)> _distintasTelefono = {};
  bool _preguntando = false;

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    _busqueda.addListener(() => setState(() {}));
    _cargar();
  }

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  // Compara cada canción del teléfono con las de Xly y con las demás
  void _compararTodo(List<AudioTelefono> lista, Set<int> yaEstan) {
    _parecidas.clear();
    final xly = List<Cancion>.of(r.biblioteca);
    final nuevas = lista.where((a) => !yaEstan.contains(a.id)).toList();
    final huellas = [
      for (final c in xly) r.huellaDe(c),
      for (final a in nuevas)
        huella(
          titulo: a.titulo,
          artista: a.artista,
          duracion: a.duracion,
          tamano: a.tamano,
        ),
    ];
    for (final (i, j, porcentaje) in buscarPares(huellas)) {
      // j > i no está garantizado: se ordena (las de Xly van primero)
      final x = i < j ? i : j, y = i < j ? j : i;
      if (y < xly.length) continue; // las dos ya están en Xly
      final b = nuevas[y - xly.length];
      if (x < xly.length) {
        _parecidas
            .putIfAbsent(b.id, () => [])
            .add((enXly: xly[x], audio: null, porcentaje: porcentaje));
      } else {
        final a = nuevas[x - xly.length];
        _parecidas
            .putIfAbsent(a.id, () => [])
            .add((enXly: null, audio: b.id, porcentaje: porcentaje));
        _parecidas
            .putIfAbsent(b.id, () => [])
            .add((enXly: null, audio: a.id, porcentaje: porcentaje));
      }
    }
  }

  // La primera coincidencia de [a] que todavía falta decidir
  _Parecida? _conflicto(AudioTelefono a) {
    for (final p in _parecidas[a.id] ?? const <_Parecida>[]) {
      final c = p.enXly;
      if (c != null) {
        final resuelta = (_distintasXly[a.id]?.contains(c.ruta) ?? false) ||
            _reemplaza.values.any((rutas) => rutas.contains(c.ruta));
        if (!resuelta) return p;
      } else {
        final otra = p.audio!;
        if (_marcadas.contains(otra) &&
            !_distintasTelefono.contains((a.id, otra)) &&
            !_distintasTelefono.contains((otra, a.id))) {
          return p;
        }
      }
    }
    return null;
  }

  void _desmarcar(int id) {
    _marcadas.remove(id);
    _reemplaza.remove(id);
  }

  FichaCancion _ficha(AudioTelefono a, String origen) => FichaCancion(
        titulo: a.titulo,
        artista: a.artista,
        origen: origen,
        duracion: a.duracion,
        tamano: a.tamano,
      );

  // Antes de marcar, si se parece a otra hay que elegir una
  Future<void> _marcar(AudioTelefono a) async {
    if (_preguntando) return;
    _preguntando = true;
    try {
      for (var p = _conflicto(a); p != null; p = _conflicto(a)) {
        final enXly = p.enXly;
        final otra = enXly != null
            ? null
            : _todas!.where((x) => x.id == p!.audio).first;
        final eleccion = await elegirEntre(
          context,
          a: enXly != null
              ? FichaCancion.de(enXly, 'Ya la tienes en Xly')
              : _ficha(otra!, 'Ya marcada'),
          b: _ficha(a, 'La que acabas de tocar'),
          porcentaje: p.porcentaje,
          sePuedeCerrar: true,
        );
        if (!mounted) return;
        switch (eleccion) {
          case Eleccion.a || null:
            setState(() => _desmarcar(a.id));
            return;
          case Eleccion.b:
            if (enXly != null) {
              _reemplaza.putIfAbsent(a.id, () => {}).add(enXly.ruta);
            } else {
              setState(() => _desmarcar(otra!.id));
            }
          case Eleccion.distintas:
            if (enXly != null) {
              _distintasXly.putIfAbsent(a.id, () => {}).add(enXly.ruta);
            } else {
              _distintasTelefono.add((a.id, otra!.id));
            }
        }
      }
      setState(() => _marcadas.add(a.id));
    } finally {
      _preguntando = false;
    }
  }

  // "Todas": marca las que no se parecen a ninguna; las demás se eligen a mano
  void _marcarTodas(List<AudioTelefono> visibles) {
    var sinMarcar = 0;
    setState(() {
      for (final a in visibles) {
        if (_yaEstan.contains(a.id) || _marcadas.contains(a.id)) continue;
        if (_conflicto(a) == null) {
          _marcadas.add(a.id);
        } else {
          sinMarcar++;
        }
      }
    });
    if (sinMarcar > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(sinMarcar == 1
            ? '1 parecida quedó sin marcar: tócala para elegir'
            : '$sinMarcar parecidas quedaron sin marcar: tócalas para elegir'),
      ));
    }
  }

  // Lo que el buscador sabe de una canción del teléfono. Si ya la tienes en
  // Xly, también valen sus playlists, favoritas y álbum
  Buscable _buscable(AudioTelefono a, Map<String, List<String>> listas) {
    final c =
        _parecidas[a.id]?.map((p) => p.enXly).whereType<Cancion>().firstOrNull;
    final base = c == null ? null : _busqueda.de(r, c, listas);
    return Buscable(
      titulo: a.titulo,
      artista: a.artista,
      extra: a.nombre,
      album: base?.album ?? '',
      listas: base?.listas ?? const [],
      favorita: base?.favorita ?? false,
      conLetra: base?.conLetra ?? false,
      conPortada: base?.conPortada ?? false,
      escuchada: base?.escuchada ?? false,
      nueva: base?.nueva ?? false,
      letra: c == null ? null : () => r.textoLetra(c.ruta),
    );
  }

  String _aviso(AudioTelefono a) {
    final p = _parecidas[a.id]?.firstOrNull;
    if (p == null) return '';
    final nombre = p.enXly?.titulo ??
        _todas!.where((x) => x.id == p.audio).firstOrNull?.titulo ??
        '';
    return '${p.porcentaje}% parecida a ${p.enXly != null ? 'una de Xly: ' : ''}$nombre';
  }

  Future<void> _cargar() async {
    setState(() {
      _todas = null;
      _error = null;
    });
    try {
      final filas =
          await canalTelefono.invokeListMethod<Map>('listar') ?? const [];
      final carpeta = await carpetaMusica();
      final lista = <AudioTelefono>[];
      final yaEstan = <int>{};
      for (final m in filas) {
        final nombre = m['nombre'] as String;
        if (!extensionesAudio.contains(nombre.split('.').last.toLowerCase())) {
          continue;
        }
        final titulo = arreglarTexto(m['titulo'] as String?) ?? '';
        final artista = arreglarTexto(m['artista'] as String?) ?? '';
        final audio = AudioTelefono(
          id: m['id'] as int,
          nombre: nombre,
          titulo: titulo.isEmpty ? sinExtension(nombre) : titulo,
          artista: artista.isEmpty || artista == '<unknown>'
              ? 'Artista desconocido'
              : artista,
          tamano: m['tamano'] as int,
          duracion: (m['duracion'] as num?)?.toInt() ?? 0,
        );
        lista.add(audio);
        final copia = File('${carpeta.path}/$nombre');
        if (copia.existsSync() && copia.lengthSync() == audio.tamano) {
          yaEstan.add(audio.id);
        }
      }
      if (!mounted) return;
      _compararTodo(lista, yaEstan);
      setState(() {
        _todas = lista;
        _yaEstan = yaEstan;
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.code == 'sin_permiso'
          ? 'Xly necesita permiso para ver tu música. Si no vuelve a '
              'preguntar, actívalo en Ajustes > Apps > Xly > Permisos.'
          : 'No se pudo leer la música del teléfono: ${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo leer la música del teléfono: $e');
    }
  }

  void _agregar() {
    final elegidas =
        _todas!.where((a) => _marcadas.contains(a.id)).toList();
    Navigator.of(context).pop();
    // Sigue en segundo plano; la biblioteca muestra el avance
    r.agregarDelTelefono(
      elegidas,
      reemplazan: {
        for (final e in _reemplaza.entries)
          if (_marcadas.contains(e.key)) e.key: e.value,
      },
      distintasDeXly: _distintasXly,
      distintasEntreSi: _distintasTelefono,
    );
  }

  Widget _cuerpo(List<AudioTelefono> visibles) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorTextoSuave)),
              const SizedBox(height: 12),
              BotonPildora(texto: 'Reintentar', onTap: _cargar),
            ],
          ),
        ),
      );
    }
    if (_todas == null) {
      return Center(
          child: CircularProgressIndicator(color: colorAcento));
    }
    if (visibles.isEmpty) {
      return Center(
        child: Text('No se encontró música',
            style: TextStyle(color: colorTextoSuave)),
      );
    }
    return ListView.builder(
      itemCount: visibles.length,
      itemBuilder: (context, i) {
        final a = visibles[i];
        final ya = _yaEstan.contains(a.id);
        return CheckboxListTile(
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: colorAcento,
          checkColor: colorFondo,
          value: ya || _marcadas.contains(a.id),
          onChanged: ya
              ? null
              : (marcada) {
                  if (marcada == true) {
                    _marcar(a);
                  } else {
                    setState(() => _desmarcar(a.id));
                  }
                },
          title: Text(a.titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colorTexto, fontSize: 16)),
          subtitle: Text(
              ya
                  ? '${a.artista} · ya está en Xly'
                  : [a.artista, _aviso(a)].where((t) => t.isNotEmpty).join('\n'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colorTextoSuave, fontSize: 13)),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final listas = r.listasPorRuta();
    final universo = {
      for (final a in _todas ?? const <AudioTelefono>[])
        a.id: _buscable(a, listas),
    };
    final visibles = filtrar<AudioTelefono>(
      _todas ?? const [],
      (a) => universo[a.id]!,
      _busqueda.texto.text,
      _busqueda.fichas,
      nombresConocidos(universo.values),
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorFondo,
        title: const Text('Tu música'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Buscador(
                controlador: _busqueda,
                universo: () => universo.values.toList(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                BotonPildora(
                  texto: 'Todas',
                  compacto: true,
                  onTap: () => _marcarTodas(visibles),
                ),
                BotonPildora(
                  texto: 'Ninguna',
                  compacto: true,
                  onTap: () => setState(() {
                    _marcadas.clear();
                    _reemplaza.clear();
                  }),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(child: _cuerpo(visibles)),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorDurazno,
                    foregroundColor: colorFondo,
                    disabledBackgroundColor: colorBoton,
                    disabledForegroundColor: colorTextoSuave,
                  ),
                  onPressed: _marcadas.isEmpty ? null : _agregar,
                  child: Text('Añadir (${_marcadas.length})',
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
