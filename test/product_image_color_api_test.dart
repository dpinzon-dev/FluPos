import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';

class _ColorOdoo extends Odoo {
  _ColorOdoo({this.present = false, this.failure})
    : super('http://localhost', 'test', 'test');
  final bool present;
  final OdooError? failure;
  int probes = 0;
  final productFields = <List<String>>[];
  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'product.product' && method == 'fields_get') {
      probes++;
      expect(args['allfields'], ['color_hex']);
      if (failure != null) throw failure!;
      return present
          ? {
              'color_hex': {'type': 'char'},
            }
          : {};
    }
    if (model == 'product.product' && method == 'search_read') {
      final fields = (args['fields'] as List).cast<String>();
      productFields.add(fields);
      return [
        {
          'id': 10,
          'display_name': 'Queso',
          'lst_price': 1000,
          'taxes_id': <int>[],
          'categ_id': false,
          'pos_categ_ids': <int>[],
          'tracking': 'none',
          'type': 'consu',
          'to_weight': false,
          'is_storable': false,
          if (fields.contains('color_hex')) 'color_hex': '#123456',
        },
      ];
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

void main() {
  final catalog = Catalog({
    'company': 1,
    'product_taxes': [],
    'product_category_paths': [],
  });
  for (final present in [false, true]) {
    test('optional color is requested only when readable: $present', () async {
      final odoo = _ColorOdoo(present: present);
      addTearDown(odoo.close);
      final product = await odoo.productByBarcode(catalog, 'code');
      expect(product!['color_hex'], present ? '#123456' : null);
      await odoo.productByBarcode(catalog, 'code');
      expect(odoo.probes, 1);
      expect(
        odoo.productFields.every(
          (fields) => fields.contains('color_hex') == present,
        ),
        isTrue,
      );
    });
  }
  test(
    'permission denial on optional metadata does not block products',
    () async {
      final odoo = _ColorOdoo(failure: const OdooError('Denied', 403));
      addTearDown(odoo.close);
      expect((await odoo.productByBarcode(catalog, 'code'))!['id'], 10);
      expect(odoo.productFields.single, isNot(contains('color_hex')));
    },
  );
  test(
    'expired login is still reported instead of hidden as a styling fallback',
    () async {
      final odoo = _ColorOdoo(failure: const OdooSignInRequired());
      addTearDown(odoo.close);
      await expectLater(
        odoo.productByBarcode(catalog, 'code'),
        throwsA(isA<OdooSignInRequired>()),
      );
      expect(odoo.productFields, isEmpty);
    },
  );
}
