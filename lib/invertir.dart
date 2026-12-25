import 'package:material_ui/material_ui.dart';

import 'auto_texto.dart';
import 'gestor_descargas.dart';
import 'main.dart';

// =============================================================
//  REVISAR ORDEN: canciones que parecen "Canción - Artista".
//  Muestra antes y después; solo cambian las marcadas.
// =============================================================
class PantallaInvertir extends StatefulWidget {
  const PantallaInvertir({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaInvertir> createState() => _PantallaInvertirState();
}

class _PantallaInvertirState extends State<PantallaInvertir> {
  final _gestor = GestorDescargas.instancia;
  late final List<Invertible> _lista = [..._gestor.invertibles];
  late final Set<String> _marcadas = {for (final i in _lista) i.ruta};

  Future<void> _aplicar() async {
    final elegidas =
        _lista.where((i) => _marcadas.contains(i.ruta)).toList();
    final nav = Navigator.of(context);
    nav.pop();
    await _gestor.aplicarInversion(widget.reproductor, elegidas);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorFondo,
        title: const Text('Revisar orden'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  for (final i in _lista)
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: colorAcento,
                      checkColor: colorFondo,
                      value: _marcadas.contains(i.ruta),
                      onChanged: (v) => setState(() => v == true
                          ? _marcadas.add(i.ruta)
                          : _marcadas.remove(i.ruta)),
                      title: AutoTexto(
                        'Antes: ${i.artistaAntes} - ${i.tituloAntes}',
                        maxLineas: 2,
                        style:
                            TextStyle(color: colorTextoSuave, fontSize: 14),
                      ),
                      subtitle: AutoTexto(
                        'Después: ${i.artista} - ${i.titulo}',
                        maxLineas: 2,
                        style: TextStyle(color: colorTexto, fontSize: 15),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  onPressed: _marcadas.isEmpty ? null : _aplicar,
                  child: Text('Invertir (${_marcadas.length})'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
