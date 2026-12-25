import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actualizador.dart';
import 'main.dart';
import 'versiones.dart';

// =============================================================
//  ACTUALIZAR: versión instalada e historial de versiones
// =============================================================
class PantallaActualizar extends StatefulWidget {
  const PantallaActualizar({super.key});

  @override
  State<PantallaActualizar> createState() => _PantallaActualizarState();
}

class _PantallaActualizarState extends State<PantallaActualizar> {
  String _instalada = '';
  List<Version>? _versiones; // null = cargando
  String _error = '';
  bool _alAbrir = true;
  final Set<String> _abiertas = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _versiones = null;
      _error = '';
    });
    final prefs = await SharedPreferences.getInstance();
    final instalada = (await PackageInfo.fromPlatform()).version;
    var versiones = <Version>[];
    var error = '';
    try {
      final respuesta = await http.get(
        Uri.https('api.github.com', '/repos/$repoActualizaciones/releases',
            {'per_page': '100'}),
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));
      if (respuesta.statusCode == 200) {
        versiones = leerVersiones(jsonDecode(respuesta.body) as List);
      } else {
        error = 'No se pudo consultar (error ${respuesta.statusCode})';
      }
    } catch (_) {
      error = 'No se pudo consultar. Revisa tu conexión';
    }
    if (!mounted) return;
    setState(() {
      _instalada = instalada;
      _alAbrir = prefs.getBool(claveBuscarAlAbrir) ?? true;
      _versiones = versiones;
      _error = error;
      _abiertas.add(instalada);
    });
  }

  Future<void> _cambiarAlAbrir() async {
    setState(() => _alAbrir = !_alAbrir);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(claveBuscarAlAbrir, _alAbrir);
  }

  @override
  Widget build(BuildContext context) {
    final versiones = _versiones;
    final nueva = versiones != null &&
        versiones.isNotEmpty &&
        esMasNueva(versiones.first.numero, _instalada);
    final estado = versiones == null
        ? 'Buscando...'
        : _error.isNotEmpty
            ? _error
            : nueva
                ? 'Hay una versión nueva: ${versiones.first.numero}'
                : 'Estás al día :3';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Volver',
                        icon: Icon(Icons.arrow_back_ios_new,
                            color: colorTexto),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Text('ACTUALIZAR',
                          style: estiloTitulo.copyWith(fontSize: 16)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Versión instalada: $_instalada',
                      style:
                          TextStyle(color: colorTextoSuave, fontSize: 18)),
                  const SizedBox(height: 4),
                  Text(estado,
                      style: TextStyle(color: colorAcento, fontSize: 18)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Material(
                      color: colorBoton,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: versiones == null
                          ? const Center(child: CircularProgressIndicator())
                          : _historial(versiones),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (nueva) ...[
                    _boton('Descargar ${versiones.first.numero}',
                        () => buscarActualizacion(context)),
                    const SizedBox(height: 8),
                  ],
                  _boton('Buscar de nuevo', versiones == null ? null : _cargar),
                  const SizedBox(height: 8),
                  _boton('Buscar al abrir: ${_alAbrir ? 'sí' : 'no'}',
                      _cambiarAlAbrir),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _boton(String texto, VoidCallback? onTap) => SizedBox(
        height: 50,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colorBoton,
            foregroundColor: colorTexto,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: onTap,
          child: Text(texto, style: const TextStyle(fontSize: 16)),
        ),
      );

  Widget _historial(List<Version> versiones) {
    const grupos = [
      'Actualizaciones grandes',
      'Actualizaciones medianas',
      'Actualizaciones pequeñas',
    ];
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        Text('Historial',
            style: TextStyle(color: colorAcento, fontSize: 14)),
        for (var tipo = 0; tipo < grupos.length; tipo++)
          if (versiones.any((v) => v.tipo == tipo)) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(grupos[tipo],
                        style: TextStyle(color: colorAcento, fontSize: 17)),
                  ),
                  Text('${versiones.where((v) => v.tipo == tipo).length}',
                      style: TextStyle(color: colorTextoSuave)),
                ],
              ),
            ),
            for (final v in versiones.where((v) => v.tipo == tipo))
              ..._entrada(v),
          ],
      ],
    );
  }

  List<Widget> _entrada(Version v) {
    final abierta = _abiertas.contains(v.numero);
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: colorFondo,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(() => abierta
                ? _abiertas.remove(v.numero)
                : _abiertas.add(v.numero)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Text(v.numero,
                      style: TextStyle(color: colorTexto, fontSize: 17)),
                  if (v.numero == _instalada)
                    Text('  · instalada',
                        style: TextStyle(color: colorAcento, fontSize: 14)),
                  const Spacer(),
                  Icon(abierta ? Icons.arrow_drop_down : Icons.arrow_right,
                      color: abierta ? colorDurazno : colorTextoSuave),
                ],
              ),
            ),
          ),
        ),
      ),
      if (abierta)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 10),
          child: Text(v.notas.isEmpty ? 'Sin notas' : v.notas,
              style: TextStyle(color: colorTexto, fontSize: 14)),
        ),
    ];
  }
}
