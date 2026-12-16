import 'package:material_ui/material_ui.dart';

import 'actualizador.dart';
import 'main.dart';
import 'pantalla_lista.dart';
import 'pantalla_menu.dart';
import 'repetidas.dart';

// =============================================================
//  LAS TRES PÁGINAS DE INICIO, para pasar deslizando el dedo:
//     Menú  <-  Reproductor  ->  Toda la biblioteca
// =============================================================
const paginaMenu = 0;
const paginaReproductor = 1;
const paginaBiblioteca = 2;

class PantallaInicio extends StatefulWidget {
  const PantallaInicio({super.key, required this.reproductor});

  final Reproductor reproductor;

  static _PantallaInicioState? _actual;

  static void ir(int pagina) => _actual?._ir(pagina);

  @override
  State<PantallaInicio> createState() => _PantallaInicioState();
}

class _PantallaInicioState extends State<PantallaInicio> {
  final _paginas = PageController(initialPage: paginaReproductor);
  int _pagina = paginaReproductor;

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    PantallaInicio._actual = this;
    // Aquí y no en cada página: esta pantalla no se destruye al deslizar
    r.alError = (mensaje) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mensaje)));
    };
    r.alRepetidas = (pares) {
      if (mounted) resolverPares(context, r, pares);
    };
    // Al abrir, mira si hay versión nueva (cuando la pantalla ya existe)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) buscarActualizacion(context);
    });
  }

  @override
  void dispose() {
    if (PantallaInicio._actual == this) PantallaInicio._actual = null;
    _paginas.dispose();
    super.dispose();
  }

  void _ir(int pagina) {
    if (!_paginas.hasClients) return;
    _paginas.animateToPage(
      pagina,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    // El botón "atrás" del teléfono vuelve primero al reproductor
    return PopScope(
      canPop: _pagina == paginaReproductor,
      onPopInvokedWithResult: (salio, _) {
        if (!salio) _ir(paginaReproductor);
      },
      child: Material(
        color: colorFondo,
        child: PageView(
          controller: _paginas,
          onPageChanged: (pagina) {
            FocusManager.instance.primaryFocus?.unfocus();
            setState(() => _pagina = pagina);
          },
          children: [
            PantallaMenu(
              reproductor: r,
              alVolver: () => _ir(paginaReproductor),
            ),
            PantallaPrincipal(reproductor: r),
            PantallaLista(
              reproductor: r,
              id: 'biblioteca',
              titulo: 'Toda la biblioteca',
              obtener: () => r.biblioteca,
              agregar: true,
              alVolver: () => _ir(paginaReproductor),
            ),
          ],
        ),
      ),
    );
  }
}
