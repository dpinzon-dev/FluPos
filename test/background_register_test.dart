import 'package:flu_pos/application/background_register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flutter_test/flutter_test.dart';

class OdooRegisterFixture extends Odoo {
  OdooRegisterFixture(this.fresh) : super('http://localhost', 'test', 'test');

  int? activeSession = 43;
  String state = 'opened';
  Catalog fresh;
  int downloads = 0;

  @override
  Future<int?> currentSession(int config) async => activeSession;

  @override
  Future<String?> sessionState(int session, int config, int company) async =>
      state;

  @override
  Future<Catalog> catalog(int configId) async {
    downloads++;
    return fresh;
  }
}

void main() {
  final cached = Catalog({
    'config': 7,
    'session': 42,
    'company': 3,
    'currency': 'COP',
    'precision': .01,
  });

  test('recupera la nueva sesión abierta sin tocar la anterior', () async {
    final fresh = Catalog({...cached.data, 'session': 43});
    final odoo = OdooRegisterFixture(fresh);
    addTearDown(odoo.close);
    expect(await fetchOpenRegister(odoo, cached), same(fresh));
    expect(cached.session, 42);
  });

  test('espera a que la caja abra y rechaza un cambio de compañía', () async {
    final odoo = OdooRegisterFixture(
      Catalog({...cached.data, 'session': 43, 'company': 9}),
    )..state = 'opening_control';
    addTearDown(odoo.close);
    expect(await fetchOpenRegister(odoo, cached), isNull);
    expect(odoo.downloads, 0);
    odoo.state = 'opened';
    expect(await fetchOpenRegister(odoo, cached), isNull);
    expect(odoo.downloads, 1);
  });
}
