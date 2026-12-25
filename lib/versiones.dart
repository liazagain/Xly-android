// =============================================================
//  HISTORIAL DE VERSIONES (solo Dart): ordena las releases de
//  GitHub en grandes (X.0.0), medianas (X.Y.0) y pequeñas
// =============================================================
class Version {
  const Version(this.numero, this.notas, this.partes);

  final String numero;
  final String notas;
  final List<int> partes; // [grande, mediana, pequeña]

  int get tipo => partes[2] != 0 ? 2 : (partes[1] != 0 ? 1 : 0);
}

// De la más nueva a la más vieja, sin borradores ni repetidas
// ("v2.0.0" y "2.0.0" son la misma: queda la que tiene notas)
List<Version> leerVersiones(List<dynamic> releases) {
  final porNumero = <String, Version>{};
  for (final r in releases) {
    if (r['draft'] == true || r['prerelease'] == true) continue;
    final m = RegExp(r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?$')
        .firstMatch('${r['tag_name']}'.trim());
    if (m == null) continue;
    final partes = [for (var i = 1; i <= 3; i++) int.parse(m[i] ?? '0')];
    final numero = partes.join('.');
    final notas = limpiarNotas('${r['body'] ?? ''}');
    if (porNumero[numero]?.notas.isNotEmpty ?? false) continue;
    porNumero[numero] = Version(numero, notas, partes);
  }
  return porNumero.values.toList()
    ..sort((a, b) {
      for (var i = 0; i < 3; i++) {
        if (a.partes[i] != b.partes[i]) return b.partes[i] - a.partes[i];
      }
      return 0;
    });
}

// Quita las marcas de Markdown y separa cada punto
String limpiarNotas(String notas) => notas
    .replaceAll('\r', '')
    .split('\n')
    .map((l) => l
        .replaceFirst(RegExp(r'^\s*#{1,6}\s*'), '')
        .replaceFirst(RegExp(r'^\s*\*\s+'), '- ')
        .replaceAll('**', '')
        .trimRight())
    .where((l) => l.trim().isNotEmpty)
    .join('\n\n');
