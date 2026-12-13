import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart';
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
  });

  final int id;
  final String nombre; // nombre del archivo, con extensión
  final String titulo;
  final String artista;
  final int tamano;
}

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
            leading: const Icon(Icons.checklist, color: colorAcento),
            title: const Text('Elegir varias de mi teléfono',
                style: TextStyle(color: colorTexto)),
            subtitle: const Text('Marca las que quieras, o todas',
                style: TextStyle(color: colorTextoSuave)),
            onTap: () => Navigator.pop(hoja, 'telefono'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open, color: colorAcento),
            title: const Text('Buscar archivos',
                style: TextStyle(color: colorTexto)),
            subtitle: const Text(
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
  String _filtro = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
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
        );
        lista.add(audio);
        final copia = File('${carpeta.path}/$nombre');
        if (copia.existsSync() && copia.lengthSync() == audio.tamano) {
          yaEstan.add(audio.id);
        }
      }
      if (!mounted) return;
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
    widget.reproductor.agregarDelTelefono(elegidas);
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
                  style: const TextStyle(color: colorTextoSuave)),
              const SizedBox(height: 12),
              BotonPildora(texto: 'Reintentar', onTap: _cargar),
            ],
          ),
        ),
      );
    }
    if (_todas == null) {
      return const Center(
          child: CircularProgressIndicator(color: colorAcento));
    }
    if (visibles.isEmpty) {
      return const Center(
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
              : (marcada) => setState(() {
                    if (marcada == true) {
                      _marcadas.add(a.id);
                    } else {
                      _marcadas.remove(a.id);
                    }
                  }),
          title: Text(a.titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: colorTexto, fontSize: 16)),
          subtitle: Text(ya ? '${a.artista} · ya está en Xly' : a.artista,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: colorTextoSuave, fontSize: 13)),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final buscado = _filtro.trim().toLowerCase();
    final visibles = (_todas ?? const <AudioTelefono>[])
        .where((a) =>
            buscado.isEmpty ||
            '${a.titulo} ${a.artista} ${a.nombre}'
                .toLowerCase()
                .contains(buscado))
        .toList();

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
              child: TextField(
                style: const TextStyle(color: colorTexto),
                decoration: const InputDecoration(
                  hintText: 'Buscar',
                  prefixIcon: Icon(Icons.search, color: colorTextoSuave),
                ),
                onChanged: (texto) => setState(() => _filtro = texto),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                BotonPildora(
                  texto: 'Todas',
                  compacto: true,
                  onTap: () => setState(() => _marcadas.addAll(visibles
                      .map((a) => a.id)
                      .where((id) => !_yaEstan.contains(id)))),
                ),
                BotonPildora(
                  texto: 'Ninguna',
                  compacto: true,
                  onTap: () => setState(_marcadas.clear),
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
