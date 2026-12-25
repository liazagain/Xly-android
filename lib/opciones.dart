import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'descargas.dart';
import 'main.dart';
import 'recargar.dart';
import 'repetidas.dart';
import 'calibrar_audio.dart';
import 'pantalla_actualizar.dart';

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
                  title: Text('Mostrar letras',
                      style: TextStyle(color: colorTexto)),
                  value: r.mostrarLetras,
                  onChanged: r.cambiarMostrarLetras,
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: Text('Animaciones de letra',
                      style: TextStyle(color: colorTexto)),
                  value: r.animarLetras,
                  onChanged: r.cambiarAnimarLetras,
                ),
                ListTile(
                  leading: Icon(Icons.headphones, color: colorTextoSuave),
                  title: Text('Retraso de audífonos',
                      style: TextStyle(color: colorTexto)),
                  subtitle: Text(
                      r.retrasoAudio == 0
                          ? 'Sin ajuste'
                          : '${r.retrasoAudio} ms',
                      style: TextStyle(color: colorTextoSuave)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PantallaCalibrar(reproductor: r),
                  )),
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: Text('Cambiar tono con la velocidad',
                      style: TextStyle(color: colorTexto)),
                  value: r.cambiarTono,
                  onChanged: r.cambiarCambioDeTono,
                ),
                SwitchListTile(
                  activeThumbColor: colorAcento,
                  title: Text('Colores según la portada',
                      style: TextStyle(color: colorTexto)),
                  value: r.coloresDePortada,
                  onChanged: r.cambiarColoresDePortada,
                ),
                const InterruptorAvisos(),
                const InterruptorElegir(),
                ListTile(
                  leading: Icon(Icons.refresh, color: colorTextoSuave),
                  title: Text('Recargar música',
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
                  leading: Icon(Icons.content_copy,
                      color: colorTextoSuave),
                  title: Text('Buscar repetidas',
                      style: TextStyle(color: colorTexto)),
                  onTap: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.push(MaterialPageRoute(
                      builder: (_) => PantallaRepetidas(reproductor: r),
                    ));
                  },
                ),
                ListTile(
                  leading:
                      Icon(Icons.system_update, color: colorTextoSuave),
                  title: Text('Actualizar',
                      style: TextStyle(color: colorTexto)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PantallaActualizar(),
                  )),
                ),
                ListTile(
                  leading: Icon(Icons.description_outlined,
                      color: colorTextoSuave),
                  title: Text('Licencias',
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
                    style: TextStyle(color: colorAcento, fontSize: 13),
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
