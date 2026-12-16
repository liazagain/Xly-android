import 'package:material_ui/material_ui.dart';

import 'consulta.dart';
import 'main.dart';

// =============================================================
//  EL BUSCADOR: campo de texto, fichas, sugerencias y ayuda.
//  Lo usan todas las pantallas que buscan canciones.
// =============================================================

// Lo escrito y las fichas puestas. Cada pantalla tiene el suyo
class ControladorBusqueda extends ChangeNotifier {
  final texto = TextEditingController();
  final List<Ficha> fichas = [];
  final Map<String, String> _letras = {}; // para no releer los archivos
  // Para no volver a preparar cada canción en cada letra que se escribe
  final Map<String, (String, Buscable)> _hechas = {};

  bool get vacia => fichas.isEmpty && texto.text.trim().isEmpty;

  // Lo que se busca, para el mensaje de "nada coincide"
  String get resumen => [
    for (final f in fichas) f.etiqueta,
    texto.text.trim(),
  ].where((t) => t.isNotEmpty).join(' + ');

  void escribir() => notifyListeners();

  void borrarTexto() {
    texto.clear();
    notifyListeners();
  }

  void usar(Sugerencia s) {
    if (!fichas.contains(s.ficha)) fichas.add(s.ficha);
    // Se queda el texto que había antes del símbolo
    final libre = separarConsulta(texto.text).libre;
    texto.text = libre.isEmpty ? '' : '$libre ';
    texto.selection = TextSelection.collapsed(offset: texto.text.length);
    notifyListeners();
  }

  void quitar(Ficha f) {
    fichas.remove(f);
    notifyListeners();
  }

  @override
  void dispose() {
    texto.dispose();
    super.dispose();
  }

  // Lo que el buscador sabe de una canción de Xly
  Buscable de(Reproductor r, Cancion c, Map<String, List<String>> listas) {
    final semana = DateTime.now()
        .subtract(const Duration(days: 7))
        .millisecondsSinceEpoch;
    final favorita = r.esFavorita(c);
    final escuchada = (r.reproducciones[c.ruta] ?? 0) > 0;
    final enListas = listas[c.ruta] ?? const <String>[];
    // Si nada de esto cambió, sirve la de antes
    final firma =
        '${c.titulo}\n${c.artista}\n${c.album}\n${c.letra.length}\n'
        '${c.portada != null}\n$favorita\n$escuchada\n${enListas.join('\n')}';
    final hecha = _hechas[c.ruta];
    if (hecha != null && hecha.$1 == firma) return hecha.$2;
    final nueva = Buscable(
      titulo: c.titulo,
      artista: c.artista,
      album: c.album,
      listas: enListas,
      favorita: favorita,
      conLetra: c.letra.isNotEmpty || r.tieneArchivoLetra(c.ruta),
      conPortada: c.portada != null,
      nueva: r.fechaDe(c) >= semana,
      escuchada: escuchada,
      letra: () => _letras.putIfAbsent(
        c.ruta,
        () => c.letra.isNotEmpty
            ? c.letra.map((l) => l.texto).join(' ')
            : r.textoLetra(c.ruta),
      ),
    );
    _hechas[c.ruta] = (firma, nueva);
    return nueva;
  }

  // Las canciones de [lista] que pasan la búsqueda
  List<Cancion> filtrarCanciones(Reproductor r, List<Cancion> lista) {
    if (vacia) return lista;
    final universo = universoDe(r);
    final conocidos = nombresConocidos(universo.values);
    final listas = r.listasPorRuta();
    return filtrar<Cancion>(
      lista,
      (c) => universo[c.ruta] ?? de(r, c, listas),
      texto.text,
      fichas,
      conocidos,
    );
  }

  // Toda la biblioteca, lista para buscar y sugerir
  Map<String, Buscable> universoDe(Reproductor r) {
    final listas = r.listasPorRuta();
    return {for (final c in r.biblioteca) c.ruta: de(r, c, listas)};
  }
}

class Buscador extends StatefulWidget {
  const Buscador({
    super.key,
    required this.controlador,
    required this.universo,
    this.pista = 'Buscar...',
  });

  final ControladorBusqueda controlador;
  // Las canciones de las que salen las sugerencias
  final List<Buscable> Function() universo;
  final String pista;

  @override
  State<Buscador> createState() => _BuscadorState();
}

class _BuscadorState extends State<Buscador> {
  final _capa = OverlayPortalController();
  final _ancla = LayerLink();
  final _foco = FocusNode();

  // Se calcula una vez mientras se escribe, no en cada letra
  List<Buscable>? _universo;

  ControladorBusqueda get c => widget.controlador;

  @override
  void initState() {
    super.initState();
    _foco.addListener(_alCambiarFoco);
    _capa.show();
  }

  @override
  void dispose() {
    _foco.dispose();
    super.dispose();
  }

  void _alCambiarFoco() {
    _universo = null;
    if (mounted) setState(() {});
  }

  List<Sugerencia> _sugerencias() {
    if (!_foco.hasFocus) return const [];
    final pendiente = separarConsulta(c.texto.text).pendiente;
    if (pendiente == null) return const [];
    final universo = _universo ??= widget.universo();
    return sugerir(pendiente, universo, nombresConocidos(universo));
  }

  // Enter: la primera sugerencia pasa a ser ficha
  void _enviar() {
    final s = _sugerencias();
    if (s.isNotEmpty) c.usar(s.first);
  }

  Widget _lista(double ancho) {
    final sugerencias = _sugerencias();
    if (sugerencias.isEmpty) return const SizedBox.shrink();
    return CompositedTransformFollower(
      link: _ancla,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomLeft,
      followerAnchor: Alignment.topLeft,
      offset: const Offset(0, 4),
      child: Align(
        alignment: Alignment.topLeft,
        child: TextFieldTapRegion(
          child: SizedBox(
            width: ancho,
            child: Material(
              color: colorBoton,
              elevation: 8,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  children: [
                    for (final s in sugerencias)
                      ListTile(
                        dense: true,
                        title: Text(
                          s.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colorTexto, fontSize: 16),
                        ),
                        subtitle: Text(
                          s.detalle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colorTextoSuave,
                            fontSize: 12,
                          ),
                        ),
                        onTap: () => c.usar(s),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _ayuda() {
    Widget fila(String ejemplo, String explicacion) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ejemplo, style: TextStyle(color: colorAcento, fontSize: 17)),
          Text(
            explicacion,
            style: TextStyle(color: colorTextoSuave, fontSize: 14),
          ),
        ],
      ),
    );
    showDialog<void>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: colorBoton,
        title: Text('Cómo buscar', style: TextStyle(color: colorTexto)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              fila(
                '!Malcolm Todd',
                'Quita ese artista. También sirve con álbum, canción o playlist',
              ),
              fila(
                '!nombre de playlist',
                'Todo menos las canciones de esa playlist',
              ),
              fila(
                '#favoritas',
                'Solo las que cumplen: '
                    '${filtrosDisponibles.keys.map((f) => '#$f').join(', ')}',
              ),
              fila(
                r'$frase de la letra',
                'Canciones cuya letra la tenga, aunque siga en otra línea',
              ),
              fila(
                'Combinar',
                'Toca la sugerencia para dejarla como etiqueta y sigue escribiendo',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Vale'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder borde(BorderSide lado) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: lado,
    );
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (c.fichas.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final f in c.fichas)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(
                          f.etiqueta,
                          style: TextStyle(color: colorTexto, fontSize: 13),
                        ),
                        backgroundColor: colorBoton,
                        deleteIconColor: colorDurazno,
                        side: BorderSide(color: colorDurazno),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => c.quitar(f),
                      ),
                    ),
                ],
              ),
            ),
          OverlayPortal(
            controller: _capa,
            overlayChildBuilder: (_) => ListenableBuilder(
              listenable: c,
              // Tan ancha como el campo
              builder: (_, _) => _lista(_ancla.leaderSize?.width ?? 280),
            ),
            child: CompositedTransformTarget(
              link: _ancla,
              child: TextField(
                controller: c.texto,
                focusNode: _foco,
                style: TextStyle(color: colorTexto),
                textInputAction: TextInputAction.search,
                onChanged: (_) {
                  _capa.show();
                  c.escribir();
                },
                onSubmitted: (_) => _enviar(),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: colorBoton,
                  isDense: true,
                  hintText: widget.pista,
                  hintStyle: TextStyle(color: colorTextoSuave),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (c.texto.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Borrar búsqueda',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.clear,
                            color: colorTextoSuave,
                            size: 18,
                          ),
                          onPressed: c.borrarTexto,
                        ),
                      IconButton(
                        tooltip: 'Cómo buscar',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.help_outline,
                          color: colorDurazno,
                          size: 20,
                        ),
                        onPressed: _ayuda,
                      ),
                    ],
                  ),
                  enabledBorder: borde(BorderSide.none),
                  focusedBorder: borde(
                    BorderSide(color: colorDurazno, width: 2),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
