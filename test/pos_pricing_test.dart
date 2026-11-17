import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flutter_test/flutter_test.dart';

class PricingOdoo extends Odoo {
  PricingOdoo() : super('http://localhost', 'test', 'test');

  bool manager = false;
  bool employeeLogin = true;
  bool enableLineDiscount = true;
  bool enableOrderDiscount = true;
  int? employee = 5;
  List<int> minimalEmployees = [5];

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'res.users' && method == 'context_get') return {'uid': 9};
    if (model == 'res.users' && method == 'has_group') {
      expect(args['ids'], [9]);
      return args['group_ext_id'] == 'point_of_sale.group_pos_user' || manager;
    }
    if (model == 'res.users' && method == 'read') {
      return [
        {
          'employee_id': employee == null ? false : [employee, 'Cajero'],
        },
      ];
    }
    if (model == 'pos.config' && method == 'read') {
      final fields = args['fields'] as List;
      if (fields.contains('minimal_employee_ids')) {
        return [
          {
            'minimal_employee_ids': minimalEmployees,
            'advanced_employee_ids': <int>[],
          },
        ];
      }
      if (fields.contains('discount_product_id')) {
        return [
          {
            'iface_discount': enableOrderDiscount,
            'discount_product_id': [90, 'Descuento'],
            'discount_pc': 5,
          },
        ];
      }
      return [
        {
          'pricelist_id': [1, 'Público'],
          'use_pricelist': true,
          'available_pricelist_ids': [1, 2],
          'module_pos_discount': true,
          'module_pos_hr': employeeLogin,
          'manual_discount': enableLineDiscount,
        },
      ];
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

void main() {
  final now = DateTime.utc(2026, 11, 16, 20);
  final catalog = Catalog({
    'config': 10,
    'session': 50,
    'company': 1,
    'precision': 0.01,
    'currency': 'COP',
    'decimals': 2,
    'pricelist': 1,
    'available_pricelists': [1, 2],
    'available_fiscal_positions': <int>[],
    'pricelists': [
      {'id': 1, 'name': 'Público'},
      {'id': 2, 'name': 'Mayorista'},
    ],
    'pricelist_rules': {
      '1': <PosRecord>[],
      '2': [
        {
          'min_quantity': 2,
          'compute_price': 'percentage',
          'base': 'pricelist',
          'base_pricelist_id': [1, 'Público'],
          'percent_price': 20,
        },
      ],
    },
    'products': [
      {
        'id': 10,
        'display_name': 'Queso',
        'lst_price': 100,
        'tax': {'id': 3, 'amount': 19, 'price_include': false},
      },
      {
        'id': 11,
        'display_name': 'Pan',
        'lst_price': 50,
        'tax': {'id': 4, 'amount': 5, 'price_include': true},
      },
    ],
    'customers': [
      {
        'id': 7,
        'name': 'Cliente',
        'property_product_pricelist': [2, 'Mayorista'],
      },
    ],
    'methods': [
      {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
    ],
    'order_discount_product': {'id': 90, 'name': 'Descuento'},
  });

  test(
    'aplica la lista del cliente y respeta un precio manual en una línea',
    () {
      final draft = ActiveOrder(
        1,
        customerId: 7,
        items: {10: 2},
        discounts: {10: 10},
      );
      final register = Register()
        ..catalog = catalog
        ..activeOrders = [draft];
      addTearDown(register.dispose);
      expect(register.customerRestriction(catalog.customers.single), isNull);
      final quote = register.quote(catalog, now);
      expect(quote.pricelistId, 2);
      expect(quote.lines.single['price_unit'], 80);
      expect(quote.lines.single['discount'], 10);
      expect(quote.total, closeTo(171.36, 0.00001));
      final paid = paidOrder(
        catalog: register.pricingCatalog(catalog),
        quote: quote,
        method: catalog.methods.single,
        time: now,
        uuid: () => 'test',
      );
      expect(paid['pricelist_id'], 2);
      expect(paid['lines'][0][2]['discount'], 10);
      draft.manualPricelistId = 1;
      final restored = ActiveOrder.fromJson(draft.toJson());
      expect(restored.manualPricelistId, 1);
      expect(restored.discounts, {10: 10});
      expect(register.quote(catalog, now).total, closeTo(214.20, 0.00001));
      draft.manualPrices[10] = 50;
      expect(register.quote(catalog, now).total, closeTo(107.10, 0.00001));
    },
  );

  test(
    'agrupa el descuento global por impuesto tras el descuento de línea',
    () {
      final quote = catalog.quote(
        {10: 2, 11: 1},
        now,
        discounts: {10: 10},
        orderDiscount: 10,
      );
      final discounts = quote.lines.where((line) => line['product_id'] == 90);
      expect(discounts.map((line) => line['price_unit']), [-18, -5]);
      expect(discounts.map((line) => line['tax_ids'][0][2]), [
        [3],
        [4],
      ]);
      expect(quote.total, closeTo(237.78, 0.00001));
      final free = catalog.quote({10: 2, 11: 1}, now, orderDiscount: 100);
      expect(free.total, 0);
      expect(
        () => catalog.quote({10: 1}, now, discounts: {10: 101}),
        throwsFormatException,
      );
    },
  );

  test('Odoo revalida el rol y los ajustes para cada tipo de cambio', () async {
    final odoo = PricingOdoo();
    addTearDown(odoo.close);
    final sale = {
      'company_id': 1,
      'pricelist_id': 2,
      'receipt_manual_pricelist': true,
      'receipt_order_discount_product': 90,
      'lines': [
        [
          0,
          0,
          {'discount': 5},
        ],
      ],
    };
    await expectLater(
      odoo.verifyOrderPricing(sale, 10),
      throwsA(isA<OdooError>()),
    );
    odoo.minimalEmployees = [];
    await odoo.verifyOrderPricing(sale, 10);
    odoo.employee = null;
    await expectLater(
      odoo.verifyOrderPricing(sale, 10),
      throwsA(isA<OdooError>()),
    );
    odoo.manager = true;
    await odoo.verifyOrderPricing(sale, 10);
    odoo.enableLineDiscount = false;
    await expectLater(
      odoo.verifyOrderPricing(sale, 10),
      throwsA(isA<OdooError>()),
    );
    odoo.enableLineDiscount = true;
    odoo.enableOrderDiscount = false;
    await expectLater(
      odoo.verifyOrderPricing(sale, 10),
      throwsA(isA<OdooError>()),
    );
    odoo.manager = false;
    odoo.employeeLogin = false;
    await odoo.verifyOrderPricing({
      ...sale,
      'receipt_order_discount_product': null,
    }, 10);
  });
}
