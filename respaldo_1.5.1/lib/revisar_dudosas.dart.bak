import 'package:material_ui/material_ui.dart';

import 'busqueda.dart';
import 'gestor_descargas.dart';
import 'main.dart';

// =============================================================
//  REVISAR CANCIONES DUDOSAS
//  Una canción es "dudosa" cuando no estoy seguro de que la versión que
//  bajé sea la correcta. Se pregunta una por una: se puede dejar la que
//  se bajó o cambiarla por una de las 3 mejores alternativas.
// =============================================================
class PantallaDudosas extends StatefulWidget {
  const PantallaDudosas({super.key});

  @override
  State<PantallaDudosas> createState() => _PantallaDudosasState();
}

class _PantallaDudosasState extends State<PantallaDudosas> {
  final _gestor = GestorDescargas.instancia;
  int _revisadas = 0;

  String _duracion(int segundos) =>
      segundos <= 0 ? '' : formato(Duration(seconds: segundos));

  void _decidir(TareaDescarga t, {InfoDescarga? candidata}) {
    _gestor.resolverDudosa(t, candidata: candidata);
    setState(() => _revisadas++);
  }

  void _dejarTodas() {
    for (final t in List<TareaDescarga>.of(_gestor.dudosas)) {
      _gestor.resolverDudosa(t);
    }
    setState(() {});
  }

  Widget _opcion(TareaDescarga t, ResultadoElegido alt) {
    final info = alt.info;
    final detalle = [
      if (info.canal.isNotEmpty) info.canal,
      if (_duracion(info.duracion).isNotEmpty) _duracion(info.duracion),
      if (alt.oficial) 'canal oficial',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colorBoton,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _decidir(t, candidata: info),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Icon(Icons.swap_horiz, color: colorAcento),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.titulo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: colorTexto,
                            fontSize: 16,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detalle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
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
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _gestor,
      builder: (context, _) {
        final pendientes = _gestor.dudosas;
        final t = pendientes.isEmpty ? null : pendientes.first;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Volver',
                            icon: const Icon(Icons.arrow_back_ios_new,
                                color: colorTexto),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: Text(
                              t == null
                                  ? 'DUDOSAS'
                                  : 'DUDOSA ${_revisadas + 1} DE ${_revisadas + pendientes.length}',
                              style: estiloTitulo.copyWith(fontSize: 16),
                            ),
                          ),
                          if (pendientes.length > 1)
                            BotonPildora(
                              texto: 'Dejar todas',
                              compacto: true,
                              onTap: _dejarTodas,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (t == null)
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.check_circle_outline,
                                    size: 64, color: colorAcento),
                                const SizedBox(height: 12),
                                const Text(
                                  'No quedan canciones por revisar',
                                  style: TextStyle(
                                      color: colorTexto, fontSize: 18),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Las que cambiaste se están bajando en segundo plano',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: colorTextoSuave),
                                ),
                                const SizedBox(height: 16),
                                BotonPildora(
                                  texto: 'Volver',
                                  onTap: () => Navigator.of(context).pop(),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: ListView(
                            children: [
                              Text(
                                t.titulo,
                                style: const TextStyle(
                                    color: colorTexto,
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if ((t.pistaCatalogo?.duracion ?? t.duracionRef) > 0)
                                    'La canción original dura ${_duracion(t.pistaCatalogo?.duracion ?? t.duracionRef)}',
                                ].join(' · '),
                                style: const TextStyle(
                                    color: colorTextoSuave, fontSize: 14),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: colorBoton,
                                  borderRadius: BorderRadius.circular(12),
                                  border:
                                      Border.all(color: colorDurazno, width: 2),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('LA QUE BAJÉ',
                                        style: TextStyle(
                                            color: colorDurazno, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    Text(
                                      t.descargada?.titulo ?? t.titulo,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: colorTexto, fontSize: 16),
                                    ),
                                    Text(
                                      [
                                        if ((t.descargada?.canal ?? '').isNotEmpty)
                                          t.descargada!.canal,
                                        if (_duracion(t.descargada?.duracion ?? 0)
                                            .isNotEmpty)
                                          _duracion(t.descargada!.duracion),
                                      ].join(' · '),
                                      style: const TextStyle(
                                          color: colorTextoSuave, fontSize: 13),
                                    ),
                                    const SizedBox(height: 10),
                                    BotonPildora(
                                      texto: 'Dejar esta',
                                      compacto: true,
                                      fondo: colorFondo,
                                      color: colorAcento,
                                      onTap: () => _decidir(t),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text('O CÁMBIALA POR UNA DE ESTAS',
                                  style: estiloTitulo.copyWith(fontSize: 12)),
                              const SizedBox(height: 8),
                              for (final alt in t.alternativas) _opcion(t, alt),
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
      },
    );
  }
}
