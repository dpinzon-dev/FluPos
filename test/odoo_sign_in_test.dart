import 'package:flu_pos/data/odoo_sign_in.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prefiere la clave persistente cuando Odoo la ofrece', () {
    expect(
      preferredKeyDuration([
        ['1', 'Un día'],
        ['90', 'Tres meses'],
        ['0', 'Persistente'],
      ]),
      '0',
    );
  });

  test('usa el mayor plazo permitido e ignora la fecha personalizada', () {
    expect(
      preferredKeyDuration([
        ['7', 'Una semana'],
        ['-1', 'Fecha personalizada'],
        ['1', 'Un día'],
        ['30', 'Un mes'],
      ]),
      '30',
    );
  });

  test('conserva el acceso de un día si falta la lista de duraciones', () {
    expect(preferredKeyDuration(null), '1');
    expect(
      preferredKeyDuration([
        ['-1', 'Fecha personalizada'],
      ]),
      '1',
    );
  });
}
