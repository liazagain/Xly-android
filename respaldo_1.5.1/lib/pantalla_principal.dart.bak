import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'actualizador.dart';
import 'main.dart';
import 'pantalla_letra.dart';
import 'pantalla_menu.dart';

// Velocidades que aparecen en el menú del botón "1x"
const velocidades = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

// =============================================================
//  PANTALLA PRINCIPAL (portada, título, letra, controles)
// =============================================================
class PantallaPrincipal extends StatefulWidget {
  const PantallaPrincipal({super.key, required this.reproductor});

  final Reproductor reproductor;

  @override
  State<PantallaPrincipal> createState() => _PantallaPrincipalState();
}

class _PantallaPrincipalState extends State<PantallaPrincipal> {
  double? arrastre; // valor de la barra mientras la arrastras

  Reproductor get r => widget.reproductor;

  @override
  void initState() {
    super.initState();
    r.alError = (mensaje) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mensaje)));
    };
    // Al abrir, mira si hay versión nueva (cuando la pantalla ya existe)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) buscarActualizacion(context);
    });
  }

  void abrirMenu() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PantallaMenu(reproductor: r)),
    );
  }

  void abrirOpciones() {
    showModalBottomSheet(
      context: context,
      backgroundColor: colorFondo,
      builder: (_) => PanelOpciones(reproductor: r),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Atajos: espacio = play/pausa, Ctrl+flechas = cambiar canción
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): r.playPausa,
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            r.siguiente,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            r.anterior,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            // Se redibuja cada vez que el reproductor avisa un cambio
            child: ListenableBuilder(
              listenable: r,
              builder: (context, _) => contenido(),
            ),
          ),
        ),
      ),
    );
  }

  Widget contenido() {
    final cancion = r.cancionActual;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Column(
            children: [
              barraSuperior(),
              const SizedBox(height: 16),
              Expanded(child: Center(child: portadaGrande(cancion))),
              const SizedBox(height: 20),
              Text(
                cancion?.titulo ?? 'Nada sonando',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: estiloTitulo.copyWith(fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 4),
              Text(
                cancion?.artista ??
                    (r.biblioteca.isEmpty
                        ? 'Agrega canciones desde ☰'
                        : 'Elige una canción con ☰'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, color: colorTextoSuave),
              ),
              letraYCorazon(cancion),
              barraProgreso(),
              const SizedBox(height: 8),
              controles(),
              const SizedBox(height: 16),
              barraInferior(),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ☰                ⚙
  Widget barraSuperior() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          tooltip: 'Menú',
          icon: const Icon(Icons.menu, color: colorTexto, size: 28),
          onPressed: abrirMenu,
        ),
        IconButton(
          tooltip: 'Opciones',
          icon: const Icon(Icons.settings, color: colorTextoSuave, size: 28),
          onPressed: abrirOpciones,
        ),
      ],
    );
  }

  void abrirLetra() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PantallaLetra(reproductor: r)),
    );
  }

  // La línea de letra en turquesa y el corazón de favorita a la derecha
  Widget letraYCorazon(Cancion? cancion) {
    var linea = r.lineaActual;
    var color = colorAcento;
    // Siempre hay algo que tocar para abrir la pantalla de letra: ♪
    // (apagado si la canción todavía no tiene letra)
    if (linea == null && cancion != null && r.mostrarLetras) {
      linea = '♪';
      if (cancion.letra.isEmpty) color = colorTextoSuave;
    }
    final favorita = cancion != null && r.esFavorita(cancion);
    return SizedBox(
      height: 56,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 52),
            child: InkWell(
              onTap: cancion == null ? null : abrirLetra,
              borderRadius: BorderRadius.circular(8),
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: linea == null
                      ? const SizedBox.shrink(key: ValueKey('sin-letra'))
                      : Text(
                          linea,
                          key: ValueKey(linea),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: linea == '♪' ? 22 : 14, color: color),
                        ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: BotonRedondo(
              icono: favorita ? Icons.favorite : Icons.favorite_border,
              tamano: 40,
              tooltip: favorita ? 'Quitar de favoritas' : 'Agregar a favoritas',
              color: favorita ? colorFavorito : colorTextoSuave,
              onTap: cancion == null ? null : () => r.alternarFavorita(cancion),
            ),
          ),
        ],
      ),
    );
  }

  // Franja de color con la portada cuadrada en el centro
  Widget portadaGrande(Cancion? cancion) {
    return LayoutBuilder(
      builder: (context, limites) {
        final lado = min(limites.maxHeight, 260.0);
        return Container(
          width: double.infinity,
          height: lado,
          color: colorMarco,
          alignment: Alignment.center,
          child: SizedBox.square(
            dimension: lado,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: cancion?.portada != null
                  ? Image.memory(
                      cancion!.portada!,
                      fit: BoxFit.cover,
                      cacheWidth: 600, // la reduce para no gastar memoria
                      gaplessPlayback: true, // sin parpadeo al cambiar
                    )
                  : Container(
                      color: colorBoton,
                      child: Icon(
                        Icons.music_note,
                        size: lado * 0.4,
                        color: colorTextoSuave,
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget barraProgreso() {
    final maximo = r.duracion.inMilliseconds.toDouble();
    final tope = maximo > 0 ? maximo : 1.0;
    final valor = (arrastre ?? r.posicion.inMilliseconds.toDouble())
        .clamp(0.0, tope)
        .toDouble();

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 10,
            activeTrackColor: colorAcento,
            inactiveTrackColor: colorBoton,
            thumbColor: const Color(0xFFDCD3CE),
            overlayColor: colorAcento.withValues(alpha: 0.15),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
            trackShape: const RoundedRectSliderTrackShape(),
          ),
          child: Slider(
            value: valor,
            max: tope,
            onChanged: r.actual == null
                ? null
                : (v) => setState(() => arrastre = v),
            onChangeEnd: (v) async {
              await r.buscar(Duration(milliseconds: v.round()));
              if (mounted) setState(() => arrastre = null);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formato(Duration(milliseconds: valor.round())),
                style: const TextStyle(color: colorTextoSuave, fontSize: 13),
              ),
              Text(
                formato(r.duracion),
                style: const TextStyle(color: colorTextoSuave, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // 🔀  ⏮  ▶  ⏭  🔁
  Widget controles() {
    final hayCanciones = r.biblioteca.isNotEmpty;
    final textoRepetir = switch (r.repetir) {
      Repetir.nada => 'Repetir: no',
      Repetir.todas => 'Repetir: toda la lista',
      Repetir.una => 'Repetir: esta canción',
    };

    // FittedBox encoge la fila si el celular es angosto
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BotonRedondo(
          icono: Icons.shuffle,
          tamano: 44,
          tooltip: r.aleatorio ? 'Aleatorio: sí' : 'Aleatorio: no',
          color: r.aleatorio ? colorDurazno : colorTextoSuave,
          onTap: r.cambiarAleatorio,
        ),
        const SizedBox(width: 8),
        BotonRedondo(
          icono: Icons.skip_previous_rounded,
          tamano: 64,
          tooltip: 'Anterior',
          onTap: r.actual == null ? null : r.anterior,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: r.sonando ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tamano: 92,
          fondo: colorDurazno,
          color: colorFondo,
          onTap: hayCanciones ? r.playPausa : null,
        ),
        const SizedBox(width: 12),
        BotonRedondo(
          icono: Icons.skip_next_rounded,
          tamano: 64,
          tooltip: 'Siguiente',
          onTap: hayCanciones ? r.siguiente : null,
        ),
        const SizedBox(width: 8),
        BotonRedondo(
          icono: r.repetir == Repetir.una ? Icons.repeat_one : Icons.repeat,
          tamano: 44,
          tooltip: textoRepetir,
          color: r.repetir == Repetir.nada ? colorTextoSuave : colorDurazno,
          onTap: r.cambiarRepetir,
        ),
      ],
      ),
    );
  }

  // Botón "1x" que abre un menú con las velocidades
  Widget botonVelocidad() {
    final cambiada = r.velocidad != 1.0;
    return PopupMenuButton<double>(
      tooltip: 'Velocidad de reproducción',
      color: colorBoton,
      padding: EdgeInsets.zero,
      onSelected: r.cambiarVelocidad,
      itemBuilder: (context) => [
        for (final v in velocidades)
          PopupMenuItem<double>(
            value: v,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: v == r.velocidad
                      ? const Icon(Icons.check, size: 18, color: colorDurazno)
                      : null,
                ),
                Text(
                  formatoVelocidad(v),
                  style: TextStyle(
                    color: v == r.velocidad ? colorDurazno : colorTexto,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: colorBoton,
          shape: BoxShape.circle,
        ),
        child: Text(
          formatoVelocidad(r.velocidad),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: cambiada ? colorDurazno : colorTextoSuave,
          ),
        ),
      ),
    );
  }

  // [1x]  🔊 ──────────── 100%
  Widget barraInferior() {
    return Row(
      children: [
        botonVelocidad(),
        const SizedBox(width: 4),
        IconButton(
          tooltip: r.volumen == 0 ? 'Quitar silencio' : 'Silenciar',
          icon: Icon(
            r.volumen == 0
                ? Icons.volume_off
                : r.volumen < 50
                    ? Icons.volume_down
                    : Icons.volume_up,
            color: colorTextoSuave,
          ),
          onPressed: r.silenciar,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: const Color(0xFFA89990),
              inactiveTrackColor: colorBoton,
              thumbColor: const Color(0xFFDCD3CE),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: r.volumen,
              max: 100,
              onChanged: r.cambiarVolumen,
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${r.volumen.round()}%',
            style: const TextStyle(color: colorTextoSuave, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
