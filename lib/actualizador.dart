import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

// Repo donde se publican las versiones (tiene que ser público)
const repoActualizaciones = 'liazagain/Xly-android';

const claveBuscarAlAbrir = 'buscarAlAbrir';

// Pregunta a GitHub por la última release y avisa si es más nueva.
// avisarSiempre: true = también dice "ya estás al día" o si hubo un error
// (para el botón manual). Al abrir la app se usa false y no molesta.
Future<void> buscarActualizacion(
  BuildContext context, {
  bool avisarSiempre = false,
}) async {
  void mensaje(String texto) {
    if (!avisarSiempre || !context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (dialogo) => AlertDialog(
        content: Text(texto),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Ok'),
          ),
        ],
      ),
    );
  }

  try {
    final respuesta = await http.get(
      Uri.https('api.github.com', '/repos/$repoActualizaciones/releases/latest'),
      headers: {'Accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 8));

    if (respuesta.statusCode == 404) {
      mensaje('Todavía no hay versiones publicadas');
      return;
    }
    if (respuesta.statusCode != 200) {
      mensaje('No se pudo consultar (error ${respuesta.statusCode})');
      return;
    }

    final datos = jsonDecode(respuesta.body) as Map<String, dynamic>;
    final nueva = (datos['tag_name'] as String).replaceFirst(RegExp('^[vV]'), '');
    final actual = (await PackageInfo.fromPlatform()).version;
    if (!esMasNueva(nueva, actual)) {
      mensaje('Ya tienes la última versión ($actual)');
      return;
    }

    // Enlace directo al APK; si no hay, la página de la release
    var enlace = datos['html_url'] as String;
    for (final archivo in datos['assets'] as List) {
      if ((archivo['name'] as String).toLowerCase().endsWith('.apk')) {
        enlace = archivo['browser_download_url'] as String;
        break;
      }
    }
    final notas = (datos['body'] as String?) ?? '';

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: Text('Xly $nueva disponible'),
        content: SingleChildScrollView(
          child: Text(notas.isEmpty ? 'Tienes la versión $actual' : notas),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Después'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogo);
              // Se descarga con el navegador; al abrirlo, Android actualiza
              launchUrl(Uri.parse(enlace),
                  mode: LaunchMode.externalApplication);
            },
            child: const Text('Descargar'),
          ),
        ],
      ),
    );
  } catch (e) {
    // Se muestra el error real para saber qué falló
    mensaje('No se pudo consultar:\n$e');
  }
}

// "1.10.0" es más nueva que "1.9.2": se compara número por número
bool esMasNueva(String remota, String local) {
  List<int> partes(String v) =>
      v.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  final a = partes(remota);
  final b = partes(local);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
