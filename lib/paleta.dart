// =============================================================
//  PALETA SEGÚN LA PORTADA (solo Dart, sin Flutter)
//  Saca el color que más pesa en la imagen y arma una paleta oscura:
//  la claridad es siempre la misma, así el texto se lee bien.
// =============================================================

import 'dart:math';
import 'dart:typed_data';

class Paleta {
  const Paleta({
    required this.fondo,
    required this.boton,
    required this.marco,
    required this.acento,
    required this.durazno,
    required this.texto,
    required this.textoSuave,
  });

  // Colores como 0xAARRGGBB
  final int fondo, boton, marco, acento, durazno, texto, textoSuave;

  List<int> get lista => [
    fondo,
    boton,
    marco,
    acento,
    durazno,
    texto,
    textoSuave,
  ];

  static Paleta deLista(List<int> c) => Paleta(
    fondo: c[0],
    boton: c[1],
    marco: c[2],
    acento: c[3],
    durazno: c[4],
    texto: c[5],
    textoSuave: c[6],
  );

  bool igual(Paleta otra) {
    for (var i = 0; i < lista.length; i++) {
      if (lista[i] != otra.lista[i]) return false;
    }
    return true;
  }

  // Un paso entre esta paleta y otra (t de 0 a 1)
  Paleta hacia(Paleta otra, double t) {
    int mezcla(int a, int b) {
      var r = 0;
      for (final d in const [24, 16, 8, 0]) {
        final x = (a >> d) & 0xFF, y = (b >> d) & 0xFF;
        r |= (x + (y - x) * t).round() << d;
      }
      return r;
    }

    final a = lista, b = otra.lista;
    return deLista([for (var i = 0; i < a.length; i++) mezcla(a[i], b[i])]);
  }
}

// Los colores de siempre (café, turquesa y durazno)
const paletaOriginal = Paleta(
  fondo: 0xFF2E2521,
  boton: 0xFF453832,
  marco: 0xFF4A3D37,
  acento: 0xFF5FE0CB,
  durazno: 0xFFF4A27E,
  texto: 0xFFF2ECE8,
  textoSuave: 0xFFBFB3AC,
);

// Tono (0-360), saturación y claridad (0-1) -> 0xFFRRGGBB
int colorHsl(double tono, double s, double l) {
  final h = (tono % 360) / 30;
  final a = s * min(l, 1 - l);
  int canal(int n) {
    final k = (n + h) % 12;
    final v = l - a * max(-1.0, min(k - 3, min(9 - k, 1.0)));
    return (v * 255).round().clamp(0, 255);
  }

  return 0xFF000000 | (canal(0) << 16) | (canal(8) << 8) | canal(4);
}

(double, double, double) _aHsl(int r, int g, int b) {
  final rf = r / 255, gf = g / 255, bf = b / 255;
  final mayor = max(rf, max(gf, bf)), menor = min(rf, min(gf, bf));
  final l = (mayor + menor) / 2;
  final d = mayor - menor;
  if (d == 0) return (0, 0, l);
  final s = d / (1 - (2 * l - 1).abs());
  double h;
  if (mayor == rf) {
    h = ((gf - bf) / d) % 6;
  } else if (mayor == gf) {
    h = (bf - rf) / d + 2;
  } else {
    h = (rf - gf) / d + 4;
  }
  return (h * 60, s.clamp(0.0, 1.0), l);
}

// [rgba] son los píxeles de la portada reducida
Paleta paletaDePixeles(Uint8List rgba) {
  const grupos = 24; // de 15 en 15 grados
  final peso = List<double>.filled(grupos, 0);
  final seno = List<double>.filled(grupos, 0);
  final coseno = List<double>.filled(grupos, 0);
  final saturacion = List<double>.filled(grupos, 0);
  var total = 0, conColor = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    total++;
    final (h, s, l) = _aHsl(rgba[i], rgba[i + 1], rgba[i + 2]);
    if (s < 0.15 || l < 0.08 || l > 0.93) continue;
    conColor++;
    final g = (h ~/ 15) % grupos;
    final p = s * (1 - (l - 0.5).abs());
    peso[g] += p;
    seno[g] += sin(h * pi / 180) * p;
    coseno[g] += cos(h * pi / 180) * p;
    saturacion[g] += s * p;
  }
  if (total == 0) return paletaOriginal;

  // Portada en blanco y negro: paleta gris
  if (conColor < total * 0.04) return _armar(30, 0.04, 30, 0.04);

  double vecinos(int g) =>
      peso[(g + grupos - 1) % grupos] * 0.5 +
      peso[g] +
      peso[(g + 1) % grupos] * 0.5;
  var principal = 0;
  for (var g = 1; g < grupos; g++) {
    if (vecinos(g) > vecinos(principal)) principal = g;
  }
  double tonoDe(int g) => atan2(seno[g], coseno[g]) * 180 / pi;
  double satDe(int g) => peso[g] == 0 ? 0 : saturacion[g] / peso[g];

  // El segundo color: uno que se distinga del principal
  int? segundo;
  for (var g = 0; g < grupos; g++) {
    final lejos = min((g - principal).abs(), grupos - (g - principal).abs());
    if (lejos < 4 || peso[g] < peso[principal] * 0.2) continue;
    if (segundo == null || vecinos(g) > vecinos(segundo)) segundo = g;
  }
  final tono = tonoDe(principal);
  return _armar(
    tono,
    satDe(principal),
    segundo == null ? tono + 150 : tonoDe(segundo),
    segundo == null ? satDe(principal) : satDe(segundo),
  );
}

Paleta _armar(double tono, double sat, double tono2, double sat2) {
  final base = (sat * 0.55).clamp(0.0, 0.38);
  return Paleta(
    fondo: colorHsl(tono, base, 0.14),
    boton: colorHsl(tono, base, 0.22),
    marco: colorHsl(tono, base, 0.25),
    acento: colorHsl(tono2, sat2 < 0.1 ? sat2 : sat2.clamp(0.55, 0.8), 0.70),
    durazno: colorHsl(tono, sat < 0.1 ? sat : sat.clamp(0.6, 0.85), 0.73),
    texto: colorHsl(tono, base * 0.6, 0.94),
    textoSuave: colorHsl(tono, base * 0.5, 0.74),
  );
}
