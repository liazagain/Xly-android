import 'package:material_ui/material_ui.dart';

// =============================================================
//  TEXTO QUE SE ACHICA PARA NO CORTARSE
//  Baja el tamaño hasta que entra; solo si ni así, pone "..."
// =============================================================
class AutoTexto extends StatelessWidget {
  const AutoTexto(
    this.texto, {
    super.key,
    required this.style,
    this.maxLineas = 1,
    this.minimo = 9,
    this.textAlign = TextAlign.start,
  });

  final String texto;
  final TextStyle style;
  final int maxLineas;
  final double minimo;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final escala = MediaQuery.textScalerOf(context);
    final direccion = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, limites) {
        var tamano = base.fontSize ?? 14;
        while (tamano > minimo) {
          final medida = TextPainter(
            text: TextSpan(
              text: texto,
              style: base.copyWith(fontSize: tamano),
            ),
            maxLines: maxLineas,
            textScaler: escala,
            textDirection: direccion,
          )..layout(maxWidth: limites.maxWidth);
          // Tampoco se parte una palabra por la mitad
          final entra = !medida.didExceedMaxLines &&
              medida.minIntrinsicWidth <= limites.maxWidth &&
              medida.height <= limites.maxHeight;
          medida.dispose();
          if (entra) break;
          tamano -= 0.5;
        }
        return Text(
          texto,
          maxLines: maxLineas,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: style.copyWith(fontSize: tamano),
        );
      },
    );
  }
}
