import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actualizador.dart';
import 'main.dart';
import 'pantalla_lista.dart';
import 'pantalla_menu.dart';
import 'repetidas.dart';

// =============================================================
//  INICIO Y NAVEGACIÓN DESDE EL REPRODUCTOR
//   - ☰ abre el menú (entra por la izquierda; se cierra deslizando)
//   - Dos toques en la portada abren la lista de la que sale la canción
//  Deslizar en el reproductor cambia de canción (pantalla_principal.dart)
// =============================================================
class PantallaInicio extends StatefulWidget {
  const PantallaInicio({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaInicio> createState() => _PantallaInicioState();
}

class _PantallaInicioState extends State<PantallaInicio> {
  Reproductor get r => widget.reproductor;

  // Guarda dónde te quedaste apenas sales de la app
  late final AppLifecycleListener _vida;

  @override
  void initState() {
    super.initState();
    _vida = AppLifecycleListener(onInactive: r.guardarSesion);
    // Aquí: esta pantalla nunca se destruye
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
      _buscarSiQuiere();
    });
  }

  Future<void> _buscarSiQuiere() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(claveBuscarAlAbrir) ?? true) {
      if (mounted) await buscarActualizacion(context);
    }
  }

  @override
  void dispose() {
    _vida.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PantallaPrincipal(reproductor: r);
}

void abrirMenu(BuildContext context, Reproductor r) {
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (ruta, _, _) => GestureDetector(
        // Deslizar hacia la izquierda vuelve al reproductor
        onHorizontalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -300) Navigator.of(ruta).pop();
        },
        child: PantallaMenu(reproductor: r),
      ),
      transitionsBuilder: (_, animacion, _, hijo) => SlideTransition(
        position: Tween(begin: const Offset(-1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animacion, curve: Curves.easeOutCubic),
        ),
        child: hijo,
      ),
    ),
  );
}

// La lista de la que salió la cola. Si ya no existe (o la canción ya no está
// en ella), se abre toda la biblioteca
void abrirListaActual(BuildContext context, Reproductor r) {
  final id = r.listaActivaId ?? 'biblioteca';
  final actual = r.cancionActual?.ruta;
  bool laTiene(List<Cancion> lista) =>
      actual == null || lista.any((c) => c.ruta == actual);

  PantallaLista? pantalla;
  if (id.startsWith('playlist:')) {
    final p = r.playlists.where((p) => 'playlist:${p.id}' == id).firstOrNull;
    if (p != null && laTiene(r.cancionesDe(p))) {
      pantalla = PantallaLista(
        reproductor: r,
        irALaActual: true,
        id: id,
        titulo: p.nombre,
        playlistId: p.id,
        mensajeVacio: 'Playlist vacía',
      );
    }
  } else if (id.startsWith('artista:')) {
    final nombre = id.substring('artista:'.length);
    if (laTiene(r.artistas[nombre] ?? const [])) {
      pantalla = PantallaLista(
        reproductor: r,
        irALaActual: true,
        id: id,
        titulo: nombre,
        obtener: () => r.artistas[nombre] ?? const [],
      );
    }
  } else if (id == 'favoritas' && laTiene(r.favoritasLista)) {
    pantalla = PantallaLista(
      reproductor: r,
      irALaActual: true,
      id: id,
      titulo: 'Favoritas',
      obtener: () => r.favoritasLista,
      mensajeVacio: 'Toca el corazón para guardar canciones aquí',
    );
  } else if (id == 'masescuchadas' && laTiene(r.masEscuchadas)) {
    pantalla = PantallaLista(
      reproductor: r,
      irALaActual: true,
      id: id,
      titulo: 'Más escuchadas',
      obtener: () => r.masEscuchadas,
      permiteOrden: false,
      mensajeVacio: 'Todavía no hay nada',
    );
  }

  final destino = pantalla ??
      PantallaLista(
        reproductor: r,
        irALaActual: true,
        id: 'biblioteca',
        titulo: 'Biblioteca',
        obtener: () => r.biblioteca,
        agregar: true,
      );
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => destino));
}
