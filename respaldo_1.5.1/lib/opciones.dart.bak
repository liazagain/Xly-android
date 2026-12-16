import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'actualizador.dart';
import 'descargas.dart';
import 'main.dart';
import 'recargar.dart';

// =============================================================
//  OPCIONES (se abre con el botón ⚙ o desde el menú)
// =============================================================
class PanelOpciones extends StatelessWidget {
  const PanelOpciones({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  Widget build(BuildContext context) {
    final r = reproductor;
    return SafeArea(
      child: ListenableBuilder(
        listenable: r,
        builder: (context, _) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Opciones',
                      style: estiloTitulo.copyWith(fontSize: 14),
                    ),
                  ),
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: const Text('Mostrar letras',
                      style: TextStyle(color: colorTexto)),
                  value: r.mostrarLetras,
                  onChanged: r.cambiarMostrarLetras,
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: const Text('Cambiar tono con la velocidad',
                      style: TextStyle(color: colorTexto)),
                  value: r.cambiarTono,
                  onChanged: r.cambiarCambioDeTono,
                ),
                const InterruptorAvisos(),
                const InterruptorElegir(),
                ListTile(
                  leading: const Icon(Icons.refresh, color: colorTextoSuave),
                  title: const Text('Recargar música',
                      style: TextStyle(color: colorTexto)),
                  onTap: () {
                    final actual = r.cancionActual;
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.push(MaterialPageRoute(
                      // La canción que suena ya viene marcada
                      builder: (_) => PantallaRecargar(
                        reproductor: r,
                        seleccionInicial:
                            actual == null ? const {} : {actual.ruta},
                      ),
                    ));
                  },
                ),
                ListTile(
                  leading:
                      const Icon(Icons.system_update, color: colorTextoSuave),
                  title: const Text('Buscar actualizaciones',
                      style: TextStyle(color: colorTexto)),
                  onTap: () =>
                      buscarActualizacion(context, avisarSiempre: true),
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined,
                      color: colorTextoSuave),
                  title: const Text('Licencias',
                      style: TextStyle(color: colorTexto)),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Xly',
                  ),
                ),
                // Versión instalada (sale de pubspec.yaml)
                FutureBuilder<PackageInfo>(
                  future: PackageInfo.fromPlatform(),
                  builder: (context, datos) => Text(
                    'Xly ${datos.data?.version ?? ''}',
                    style: const TextStyle(color: colorAcento, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          );
        },
      ),
    );
  }
}
