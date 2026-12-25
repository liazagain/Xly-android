import 'package:flutter_test/flutter_test.dart';
import 'package:mi_reproductor_android/consulta.dart';

Buscable c(String titulo, [String artista = 'Artista', String letra = '']) =>
    Buscable(titulo: titulo, artista: artista, letra: () => letra);

final biblioteca = [
  c('Heat Waves', 'Glass Animals'),
  c('Are You Mad', 'Artista', 'are you mad at me\ntell me what I did'),
  c('Someone Like You', 'Adele', 'never mind I will find\nsomeone like you'),
  c('Believer', 'Imagine Dragons'),
  c('Hacer el amor', 'Otro'),
];

List<Hallazgo<Buscable>> probar(String texto) => buscar(
  biblioteca,
  (b) => b,
  texto,
  const [],
  nombresConocidos(biblioteca),
);

void main() {
  const casos = {
    'r u sad': 'Are You Mad',
    'r u mad': 'Are You Mad',
    'rusad': 'Are You Mad',
    'areyoumad': 'Are You Mad',
    'are yuo mad': 'Are You Mad',
    'aym': 'Are You Mad',
    'some one like u': 'Someone Like You',
    'beleiver': 'Believer',
    'belivr': 'Believer',
    'hear waves': 'Heat Waves',
    'heat wabes': 'Heat Waves',
    'aser el amor': 'Hacer el amor',
    'glas animls': 'Heat Waves',
    r'$r u mad at mi': 'Are You Mad',
    r'$nevermind i find': 'Someone Like You',
    r'$tell me wat did': 'Are You Mad',
  };
  casos.forEach((escrito, esperado) {
    test('"$escrito" -> $esperado', () {
      final r = probar(escrito);
      expect(r, isNotEmpty);
      expect(r.first.item.titulo, esperado);
    });
  });

  test('la letra trae el trozo que coincidió', () {
    expect(probar(r'$someone lik').first.fragmento, 'someone like you');
  });

  test('sin sentido no devuelve toda la biblioteca', () {
    expect(probar('zzzzqqqq'), isEmpty);
  });

  test('"!" sigue siendo estricto', () {
    expect(probar('!Adele').map((h) => h.item.artista), isNot(contains('Adele')));
  });
}
