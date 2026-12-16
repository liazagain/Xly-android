import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'coincidencia.dart';
import 'main.dart';

// =============================================================
//  CANCIONES REPETIDAS
//  La ventana "elige una" y la pantalla "Buscar repetidas".
// =============================================================

enum Eleccion { a, b, distintas }

// Lo que se muestra de cada una de las dos
class FichaCancion {
  const FichaCancion({
    required this.titulo,
    required this.artista,
    required this.origen,
    this.duracion = 0,
    this.tamano = 0,
    this.cancion,
  });

  final String titulo;
  final String artista;
  final String origen; // "En Xly", "En tu teléfono"...
  final int duracion;
  final int tamano;
  final Cancion? cancion; // para la portada

  factory FichaCancion.de(Cancion c, String origen) {
    var tamano = 0;
    try {
      tamano = File(c.ruta).lengthSync();
    } catch (_) {}
    return FichaCancion(
      titulo: c.titulo,
      artista: c.artista,
      origen: origen,
      duracion: c.duracion,
      tamano: tamano,
      cancion: c,
    );
  }

  String get detalle => [
    if (duracion > 0) formato(Duration(seconds: duracion)),
    if (tamano > 0) '${(tamano / (1024 * 1024)).toStringAsFixed(1)} MB',
    if (cancion != null) cancion!.letra.isEmpty ? 'sin letra' : 'con letra',
  ].join(' · ');
}

Widget _opcion(FichaCancion f, VoidCallback onTap) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: colorFondo,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              if (f.cancion != null) ...[
                Miniatura(cancion: f.cancion!),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.origen,
                      style: TextStyle(color: colorDurazno, fontSize: 12),
                    ),
                    Text(
                      f.titulo,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colorTexto, fontSize: 16),
                    ),
                    Text(
                      f.artista,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colorAcento, fontSize: 14),
                    ),
                    if (f.detalle.isNotEmpty)
                      Text(
                        f.detalle,
                        style: TextStyle(color: colorTextoSuave, fontSize: 12),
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

// Se toca la que se quiere conservar. null = la cerró sin decidir
// (solo posible con [sePuedeCerrar])
Future<Eleccion?> elegirEntre(
  BuildContext context, {
  required FichaCancion a,
  required FichaCancion b,
  required int porcentaje,
  bool sePuedeCerrar = false,
}) {
  return showDialog<Eleccion>(
    context: context,
    barrierDismissible: sePuedeCerrar,
    builder: (dialogo) => PopScope(
      canPop: sePuedeCerrar,
      child: AlertDialog(
        backgroundColor: colorBoton,
        title: Text(
          '$porcentaje% de coincidencia',
          style: TextStyle(color: colorTexto),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Toca la que quieres conservar:',
                style: TextStyle(color: colorTextoSuave),
              ),
              const SizedBox(height: 10),
              _opcion(a, () => Navigator.pop(dialogo, Eleccion.a)),
              _opcion(b, () => Navigator.pop(dialogo, Eleccion.b)),
            ],
          ),
        ),
        actions: [
          if (porcentaje < umbralSegura)
            TextButton(
              onPressed: () => Navigator.pop(dialogo, Eleccion.distintas),
              child: const Text('No son la misma'),
            ),
          if (sePuedeCerrar)
            TextButton(
              onPressed: () => Navigator.pop(dialogo),
              child: const Text('Después'),
            ),
        ],
      ),
    ),
  );
}

// Las ventanas salen de una en una, aunque lleguen varias tandas a la vez
Future<void> _fila = Future.value();

Future<void> resolverPares(
  BuildContext context,
  Reproductor r,
  List<ParRepetido> pares,
) {
  return _fila = _fila
      .then((_) async {
        for (final par in pares) {
          // Puede que una ya se haya quitado al resolver otra pareja
          if (!context.mounted || !r.sigueSiendoPar(par)) continue;
          await resolverPar(context, r, par);
        }
      })
      .catchError((Object e) {
        r.alError?.call('No se pudo quitar la repetida: $e');
      });
}

Future<void> resolverPar(
  BuildContext context,
  Reproductor r,
  ParRepetido par, {
  bool sePuedeCerrar = false,
}) async {
  // Si una llegó bastante después, es la nueva
  final diferencia = r.fechaDe(par.b) - r.fechaDe(par.a);
  final (nombreA, nombreB) = diferencia > 60000
      ? ('La que ya tenías', 'La nueva')
      : diferencia < -60000
      ? ('La nueva', 'La que ya tenías')
      : ('Opción 1', 'Opción 2');
  final eleccion = await elegirEntre(
    context,
    a: FichaCancion.de(par.a, nombreA),
    b: FichaCancion.de(par.b, nombreB),
    porcentaje: par.porcentaje,
    sePuedeCerrar: sePuedeCerrar,
  );
  if (!r.sigueSiendoPar(par)) return;
  switch (eleccion) {
    case Eleccion.a:
      await r.conservar(par.a, par.b);
    case Eleccion.b:
      await r.conservar(par.b, par.a);
    case Eleccion.distintas:
      r.marcarDistintas(par.a.ruta, par.b.ruta);
    case null:
      break;
  }
}

class PantallaRepetidas extends StatefulWidget {
  const PantallaRepetidas({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaRepetidas> createState() => _PantallaRepetidasState();
}

class _PantallaRepetidasState extends State<PantallaRepetidas> {
  Reproductor get r => widget.reproductor;

  // Se calcula al entrar y después de cada decisión, no en cada redibujo
  late List<ParRepetido> pares = r.buscarRepetidas();

  Future<void> _resolver(ParRepetido par) async {
    await resolverPar(context, r, par, sePuedeCerrar: true);
    if (mounted) setState(() => pares = r.buscarRepetidas());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Volver',
                        icon: Icon(Icons.arrow_back_ios_new, color: colorTexto),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Text(
                        'REPETIDAS',
                        style: estiloTitulo.copyWith(fontSize: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: pares.isEmpty
                        ? Center(
                            child: Text(
                              'No hay canciones repetidas :3',
                              style: TextStyle(color: colorAcento),
                            ),
                          )
                        : ListView.builder(
                            itemCount: pares.length,
                            itemBuilder: (context, i) {
                              final par = pares[i];
                              return TarjetaLista(
                                titulo: par.a.titulo,
                                subtitulo:
                                    '${par.porcentaje}% · ${par.b.titulo}',
                                mosaico: [par.a],
                                onTap: () => _resolver(par),
                              );
                            },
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
