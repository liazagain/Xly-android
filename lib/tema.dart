import 'package:material_ui/material_ui.dart';

// =============================================================
//  COLORES Y FUENTE (cámbialos aquí y cambia toda la app)
// =============================================================
const colorFondo = Color(0xFF2E2521); // café oscuro del fondo
const colorBoton = Color(0xFF453832); // círculos de los botones
const colorMarco = Color(0xFF4A3D37); // franja detrás de la portada
const colorAcento = Color(0xFF5FE0CB); // turquesa (barra de progreso, letras)
const colorDurazno = Color(0xFFF4A27E); // botón de play y modos activos
const colorFavorito = Color(0xFFFF7A93); // rosado del corazón y "Salir"
const colorTexto = Color(0xFFF2ECE8);
const colorTextoSuave = Color(0xFFBFB3AC);
const fuente = 'VT323'; // texto normal
const fuenteTitulo = 'PressStart2P'; // títulos
const fuenteRespaldo = 'FusionPixel'; // japonés, chino, coreano...
const escalaTexto = 1.2; // VT323 se ve pequeña, se agranda un poco

// Estilo para títulos (PressStart2P es muy ancha: usa tamaños chicos)
const estiloTitulo = TextStyle(
  fontFamily: fuenteTitulo,
  fontFamilyFallback: [fuenteRespaldo],
  color: colorTexto,
);
