import 'package:flu_pos/presentation/checkout/customer_picker.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/checkout/payment_page.dart';
import 'package:flu_pos/presentation/checkout/receipt_page.dart';
import 'package:flu_pos/domain/pos.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/domain/currency_format.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/catalog_navigation.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';
import 'package:flu_pos/presentation/checkout/quick_add_sheet.dart';
import 'package:flu_pos/presentation/orders/refund_page.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flu_pos/presentation/settings/printer_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

final fixture = Catalog({
  'config': 1,
  'session': 51,
  'company': 1,
  'currency': 'COP',
  'decimals': 0,
  'precision': 1,
  'pricelist': 1,
  'global_tax': true,
  'cash_only': true,
  'rounding': {'rounding': 50, 'rounding_method': 'HALF-UP'},
  'methods': [
    {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
    {'id': 2, 'name': 'Tarjeta', 'type': 'bank'},
  ],
  'rules': [
    {
      'product_tmpl_id': [10, 'Prueba'],
      'min_quantity': 2,
      'base': 'standard_price',
      'compute_price': 'formula',
      'price_markup': 20,
      'price_round': 50,
    },
  ],
  'products': [
    {
      'id': 10,
      'display_name': 'Prueba',
      'lst_price': 1000,
      'standard_price': 813,
      'product_tmpl_id': [10, 'Prueba'],
      'category_path': [1],
      'tax': {'id': 51, 'amount': 19, 'price_include': false},
    },
  ],
});
final time = DateTime.utc(2026, 11, 12, 12);

class ClosingOdoo extends Odoo {
  ClosingOdoo(this.state, {this.closeDuringSend = false})
    : super('http://localhost', 'test', 'test');

  String state;
  final bool closeDuringSend;
  final writes = <PosRecord>[];

  @override
  Future<bool> canCreateOrders(int company) async => true;

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'pos.session' && method == 'search_read') {
      return <PosRecord>[
        {'id': 51, 'state': state},
      ];
    }
    if (model == 'pos.order' && method == 'search_read') return <PosRecord>[];
    if (model == 'pos.order' && method == 'sync_flupos_order') {
      writes.add(args);
      if (closeDuringSend) {
        state = 'closed';
        throw const SessionClosed();
      }
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

class RefundOdoo extends ClosingOdoo {
  RefundOdoo(this.lines) : super('opened', closeDuringSend: true);

  final List<PosRecord> lines;

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (method == 'read') {
      if (model == 'pos.order') {
        return <PosRecord>[
          {
            'id': 14,
            'config_id': [1, 'Caja'],
            'state': 'paid',
            'fiscal_position_id': false,
            'account_move': false,
            'payment_ids': [41],
            'lines': [71, 72],
          },
        ];
      }
      if (model == 'pos.payment') {
        return <PosRecord>[
          {
            'payment_method_id': [1, 'Efectivo'],
            'is_change': false,
          },
        ];
      }
      if (model == 'pos.order.line') {
        return [
          for (final line in lines)
            {
              ...line,
              'pack_lot_ids': <int>[],
              'combo_line_ids': <int>[],
              'combo_parent_id': false,
              'custom_attribute_value_ids': <int>[],
            },
        ];
      }
    }
    return super.call(model, method, args, responseTimeout: responseTimeout);
  }
}

class BarcodeOdoo extends Odoo {
  BarcodeOdoo(this.products) : super('http://localhost', 'test', 'test');

  final List<PosRecord> products;
  late PosRecord searchArgs;

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'product.product' && method == 'fields_get') return {};
    if (model == 'product.product' && method == 'search_read') {
      searchArgs = args;
      return products;
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

class PricePermissionOdoo extends Odoo {
  PricePermissionOdoo() : super('http://localhost', 'test', 'test');
  bool restricted = false;
  bool manager = false;
  int groupChecks = 0;

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'pos.config' && method == 'read') {
      expect(args['ids'], [1]);
      expect(args['context']['allowed_company_ids'], [1]);
      return <PosRecord>[
        {'restrict_price_control': restricted},
      ];
    }
    if (model == 'res.users' && method == 'context_get') return {'uid': 7};
    if (model == 'res.users' && method == 'has_group') {
      groupChecks++;
      expect(args['ids'], [7]);
      expect(args['group_ext_id'], 'point_of_sale.group_pos_manager');
      return manager;
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

class CustomerDocumentOdoo extends Odoo {
  CustomerDocumentOdoo({required this.supportsDocumentType})
    : super('http://localhost', 'test', 'test');

  final bool supportsDocumentType;
  static const documentTypeField = 'l10n_latam_identification_type_id';

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    expect(model, 'res.partner');
    if (method == 'fields_get') {
      expect(args['allfields'], [documentTypeField]);
      return {
        if (supportsDocumentType) documentTypeField: {'type': 'many2one'},
      };
    }
    expect(method, 'search_read');
    expect(args['fields'], contains('vat'));
    expect(
      (args['fields'] as List).contains(documentTypeField),
      supportsDocumentType,
    );
    return [
      {
        'id': 7,
        'name': 'Cliente de prueba',
        'vat': '101234567',
        if (supportsDocumentType)
          documentTypeField: [1, 'Cédula de ciudadanía'],
      },
    ];
  }
}

class SearchCheckoutRegister extends Register {
  @override
  Future<PosRecord?> checkout(
    Catalog snapshot,
    Quote quote,
    PosRecord method,
    int? partner, {
    double? tendered,
    List<PaymentPart>? payments,
    bool acceptClosedSession = false,
  }) async => paidOrder(
    catalog: snapshot,
    quote: quote,
    method: method,
    time: time,
    uuid: () => 'search-checkout',
    tendered: tendered,
    payments: payments,
  );
}

void main() {
  test(
    'lee el número del cliente con o sin localización latinoamericana',
    () async {
      for (final enabled in [true, false]) {
        final odoo = CustomerDocumentOdoo(supportsDocumentType: enabled);
        addTearDown(odoo.close);
        final contact = await odoo.receiptCustomer(fixture, [7, 'Cliente']);
        expect(contact?['vat'], '101234567');
        expect(
          contact?.containsKey(CustomerDocumentOdoo.documentTypeField),
          enabled,
        );
      }
    },
  );

  testWidgets('el buscador se puede borrar y se limpia al guardar la venta', (
    tester,
  ) async {
    final register = SearchCheckoutRegister()
      ..catalog = Catalog({
        ...fixture.data,
        'name': 'Caja de prueba',
        'categories': [],
        'customers': [],
        'methods': [
          {'id': 2, 'name': 'Tarjeta', 'type': 'bank'},
        ],
      })
      ..activeOrders = [
        ActiveOrder(1, items: {10: 1}),
      ];
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: SalePage(register: register),
      ),
    );
    final search = find.widgetWithText(
      TextField,
      'Buscar por nombre, referencia o código',
    );
    await tester.enterText(search, 'sin coincidencia');
    await tester.pumpAndSettle();
    expect(find.text('Prueba'), findsNothing);
    await tester.tap(find.byTooltip('Borrar búsqueda'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(find.text('Prueba'), findsOneWidget);
    await tester.enterText(search, 'Prueba');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver carrito'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cobrar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar cobro'));
    await tester.pumpAndSettle();
    expect(find.text('Venta guardada'), findsOneWidget);
    await tester.tap(find.text('Nueva orden'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(find.byTooltip('Borrar búsqueda'), findsNothing);
  });

  test('Odoo no recibe ventas hechas sin caja en días anteriores', () async {
    final odoo = ClosingOdoo('opened');
    addTearDown(odoo.close);
    final yesterday = DateTime.now().subtract(const Duration(days: 2));
    final order = {
      'uuid': 'venta-sin-caja',
      'session_id': 51,
      'company_id': 1,
      'date_order': odooDate(yesterday),
      'receipt_sold_without_session': true,
    };
    await expectLater(
      odoo.send(order, 1, 1),
      throwsA(isA<SaleReconciliationExpired>()),
    );
    expect(odoo.writes, isEmpty);
  });

  test('los índices de color coinciden con la paleta de Odoo 19', () {
    expect(List.generate(12, categoryColor), const [
      null,
      Color(0xFFEE2D2D),
      Color(0xFFDC8534),
      Color(0xFFE8BB1D),
      Color(0xFF5794DD),
      Color(0xFF9F628F),
      Color(0xFFDB8865),
      Color(0xFF41A9A2),
      Color(0xFF304BE0),
      Color(0xFFEE2F8A),
      Color(0xFF61C36E),
      Color(0xFF9872E6),
    ]);
    for (final value in [null, false, -1, 12]) {
      expect(categoryColor(value), isNull);
    }
  });

  testWidgets('mantener presionado el precio abre el editor en el carrito', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final register = Register()
      ..catalog = Catalog({
        ...fixture.data,
        'name': 'Caja de prueba',
        'categories': [],
        'customers': [],
        'can_set_price': true,
        'products': [
          ...fixture.products,
          {'id': 11, 'display_name': 'Sin Registro', 'lst_price': 0},
        ],
      })
      ..activeOrders = [
        ActiveOrder(
          1,
          items: {10: 2},
          quickItems: [const QuickSaleLine(11, 6000, 3)],
        ),
      ];
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: SalePage(register: register),
      ),
    );
    await tester.tap(find.text('Ver carrito'));
    await tester.pumpAndSettle();
    final regularPrice = find.text('Und. COP 1.190 × 2');
    final quickPrice = find.text('Und. COP 6.000 × 3');
    expect(
      tester.getTopLeft(quickPrice).dx,
      tester.getTopLeft(regularPrice).dx,
    );
    expect(tester.getSize(quickPrice), tester.getSize(regularPrice));
    expect(
      tester.getTopRight(find.text('COP 18.000')).dx,
      tester.getTopRight(find.text('COP 2.380')).dx,
    );
    await tester.longPress(regularPrice);
    await tester.pumpAndSettle();
    expect(find.text('Cambiar precio unitario'), findsOneWidget);
    expect(find.text('1.190 COP'), findsOneWidget);
    final keypad = find.byType(NumericKeypad);
    await tester.tap(find.descendant(of: keypad, matching: find.text('2')));
    await tester.tap(find.descendant(of: keypad, matching: find.text('00')));
    await tester.pumpAndSettle();
    expect(find.text('Total de la línea · COP 400'), findsOneWidget);
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Conéctate a Odoo para verificar el permiso de cambiar precios.',
      ),
      findsOneWidget,
    );
    expect(register.activeOrder.manualPrices, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  test('Odoo exige responsable cuando la caja restringe precios', () async {
    final odoo = PricePermissionOdoo();
    addTearDown(odoo.close);
    expect(await odoo.canChangePrices(1, 1), isTrue);
    expect(odoo.groupChecks, 0);
    odoo.restricted = true;
    expect(await odoo.canChangePrices(1, 1), isFalse);
    odoo.manager = true;
    expect(await odoo.canChangePrices(1, 1), isTrue);
    expect(odoo.groupChecks, 2);
  });

  test(
    'el precio manual de una línea persiste y aplica los impuestos del POS',
    () {
      final product = fixture.products.single;
      final price = fixture.priceWithoutAddedTax(product, 1300);
      final draft = ActiveOrder(1, items: {10: 2}, manualPrices: {10: price});
      final restored = ActiveOrder.fromJson(draft.toJson());
      final register = Register()
        ..catalog = fixture
        ..activeOrders = [restored];
      addTearDown(register.dispose);
      final edited = register.quote(fixture, time);
      final normal = fixture.quote({10: 2}, time);
      expect(edited.total, 2600);
      expect(edited.lines.single['price_type'], 'manual');
      expect(edited.lines.single['price_unit'], price);
      expect(normal.total, 2380);
      expect(normal.lines.single.containsKey('price_type'), isFalse);
      expect(fixture.quote({10: 2}, time, manualPrices: {10: 0}).total, 0);
    },
  );

  testWidgets(
    'las categorías se ajustan al ancho y se desplazan con el catálogo',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final register = Register()
        ..catalog = Catalog({
          ...fixture.data,
          'name': 'Caja de prueba',
          'categories': [
            for (var id = 1; id <= 8; id++)
              {
                'id': id,
                'name': 'Categoría $id',
                'parent_id': false,
                'color': id == 8 ? 0 : id,
              },
            {
              'id': 10,
              'name': 'Subcategoría',
              'parent_id': [1, 'Categoría 1'],
              'color': 8,
            },
            {
              'id': 11,
              'name': 'Tercer nivel',
              'parent_id': [10, 'Subcategoría'],
              'color': 3,
            },
          ],
          'products': [
            for (var id = 1; id <= 24; id++)
              {
                'id': 100 + id,
                'display_name': 'Producto $id',
                'pos_categ_ids': [if (id == 24) 2 else 10],
                'lst_price': 1000,
                'unsupported': false,
              },
          ],
        });
      addTearDown(register.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: SalePage(register: register),
        ),
      );
      final scroll = find.byType(CustomScrollView);
      final first = find.widgetWithText(ChoiceChip, 'Categoría 1');
      final last = find.widgetWithText(ChoiceChip, 'Categoría 8');
      final child = find.widgetWithText(ChoiceChip, 'Subcategoría');
      final grandchild = find.widgetWithText(ChoiceChip, 'Tercer nivel');
      final all = find.widgetWithText(ChoiceChip, 'Todos');

      expect(last.hitTestable(), findsOneWidget);
      expect(
        tester.widget<ChoiceChip>(first).backgroundColor,
        const Color(0xFFEE2D2D),
      );
      expect(tester.widget<ChoiceChip>(last).backgroundColor, isNull);
      expect(
        tester.getTopLeft(last).dy,
        greaterThan(tester.getTopLeft(first).dy),
      );
      expect(child, findsNothing);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(child.hitTestable(), findsOneWidget);
      expect(
        tester.widget<ChoiceChip>(child).backgroundColor,
        const Color(0xFF304BE0),
      );
      expect(tester.widget<ChoiceChip>(child).labelStyle?.color, Colors.white);
      expect(
        tester.getTopLeft(child).dy,
        greaterThan(tester.getBottomLeft(last).dy),
      );
      expect(tester.widget<ChoiceChip>(first).selected, isTrue);
      expect(
        tester.widget<ChoiceChip>(first).selectedColor,
        const Color(0xFFEE2D2D),
      );
      expect(tester.widget<ChoiceChip>(first).side?.width, 2);
      expect(grandchild, findsNothing);
      await tester.tap(child);
      await tester.pumpAndSettle();
      expect(grandchild, findsOneWidget);
      expect(
        tester.getTopLeft(grandchild).dy,
        greaterThan(tester.getBottomLeft(child).dy),
      );
      await tester.ensureVisible(grandchild);
      await tester.pumpAndSettle();
      await tester.tap(grandchild);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(grandchild).selected, isTrue);
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(child, findsNothing);
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);

      await tester.drag(scroll, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(first.hitTestable(), findsNothing);
      expect(last.hitTestable(), findsNothing);
      expect(find.byType(ProductTile).hitTestable(), findsWidgets);
      expect(find.byTooltip('Escanear código').hitTestable(), findsOneWidget);

      await tester.drag(scroll, const Offset(0, 800));
      await tester.pumpAndSettle();
      expect(first.hitTestable(), findsOneWidget);
      expect(last.hitTestable(), findsOneWidget);
    },
  );

  test(
    'el escaneo busca por código exacto fuera del catálogo visible',
    () async {
      final odoo = BarcodeOdoo([
        {
          'id': 78,
          'barcode': '0078',
          'display_name': 'Producto sin categoría POS',
          'available_in_pos': false,
          'pos_categ_ids': <int>[],
          'tracking': 'none',
          'type': 'consu',
          'taxes_id': [51],
          'categ_id': [9, 'Despensa'],
          'lst_price': 1000,
        },
      ]);
      addTearDown(odoo.close);
      final catalog = Catalog({
        ...fixture.data,
        'available_categories': [800],
        'product_taxes': [
          {'id': 51, 'amount': 19, 'amount_type': 'percent'},
        ],
        'product_category_paths': [
          {'id': 9, 'parent_path': '1/9/'},
        ],
      });
      final found = await odoo.productByBarcode(catalog, '0078');
      expect(odoo.searchArgs['domain'], [
        ['active', '=', true],
        ['barcode', '=', '0078'],
        ['sale_ok', '=', true],
        [
          'company_id',
          'in',
          [false, 1],
        ],
      ]);
      expect(odoo.searchArgs['context'], {
        'allowed_company_ids': [1],
      });
      expect(found?['unsupported'], isFalse);
      expect(found?['category_path'], [1, 9]);
      expect(found?['tax']['id'], 51);
      expect(catalog.products.map((row) => row['id']), [10]);
      odoo.products.add({...odoo.products.single, 'id': 79});
      await expectLater(
        odoo.productByBarcode(catalog, '0078'),
        throwsA(isA<OdooError>()),
      );
    },
  );

  test('la orden local conserva el producto escaneado para cobrarlo', () {
    final item = {
      'id': 78,
      'display_name': 'Producto escaneado',
      'lst_price': 1000,
      'to_weight': true,
      'uom_id': [12, 'kg'],
      'tax': {'id': 51, 'amount': 19, 'price_include': false},
    };
    final draft = ActiveOrder(1, items: {78: .5}, scannedProducts: {78: item});
    final restored = ActiveOrder.fromJson(draft.toJson());
    final register = Register()
      ..catalog = fixture
      ..activeOrders = [restored];
    addTearDown(register.dispose);
    expect(register.saleCatalog.products.last, item);
    expect(fixture.products.map((row) => row['id']), [10]);
    final quote = register.quote(fixture, time);
    expect(quote.total, 595);
    expect(quote.lines.single['qty'], .5);
    expect(quote.lines.single['product_id'], 78);
    register.activeOrders.add(ActiveOrder(2));
    register.activeOrderId = 2;
    expect(register.saleCatalog, same(fixture));
  });

  testWidgets('el selector aplica las reglas de clientes de la caja', (
    tester,
  ) async {
    final basic = {'id': 1, 'name': 'Cliente básico', 'vat': '12345'};
    final external = {
      'id': 2,
      'name': 'Cliente con reglas externas',
      'property_product_pricelist': [20, 'Ventas'],
      'fiscal_position_id': [21, 'Otro punto de venta'],
    };
    final register = Register()
      ..catalog = Catalog({
        ...fixture.data,
        'available_pricelists': [1, 30],
        'available_fiscal_positions': [31],
        'customers': [
          basic,
          external,
          {
            'id': 3,
            'name': 'Cliente con tarifa especial',
            'property_product_pricelist': [30, 'Tarifa especial'],
          },
          {
            'id': 4,
            'name': 'Cliente con posición fiscal especial',
            'fiscal_position_id': [31, 'Posición especial'],
          },
        ],
      });
    addTearDown(register.dispose);
    PosRecord? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showModalBottomSheet<PosRecord>(
                context: context,
                builder: (_) => CustomerPicker(register: register),
              );
            },
            child: const Text('Clientes'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Clientes'));
    await tester.pumpAndSettle();
    ListTile customerTile(String name) => tester.widget(
      find.ancestor(of: find.text(name), matching: find.byType(ListTile)),
    );
    expect(customerTile('Cliente básico').enabled, isTrue);
    expect(customerTile('Cliente con reglas externas').enabled, isTrue);
    expect(customerTile('Cliente con tarifa especial').enabled, isFalse);
    final fiscal = find.text('Cliente con posición fiscal especial');
    final customerList = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(fiscal, 100, scrollable: customerList);
    expect(
      customerTile('Cliente con posición fiscal especial').enabled,
      isFalse,
    );
    final externalTile = find.text('Cliente con reglas externas');
    await tester.scrollUntilVisible(
      externalTile,
      -100,
      scrollable: customerList,
    );
    await tester.tap(externalTile);
    await tester.pumpAndSettle();
    expect(selected, external);
    register.activeOrder.customerId = external['id'] as int;
    expect(register.customer, external);
  });

  test(
    'COP conserva las teclas 00 y 000 con precisión contable de dos decimales',
    () {
      final catalog = Catalog({
        ...fixture.data,
        'decimals': 2,
        'precision': .01,
      });
      expect(catalog.currencyFormat.keypad(catalog.decimals), [
        '0',
        '00',
        '000',
      ]);
      expect(catalog.inputDecimals, 0);
      expect(catalog.money(1.25), 'COP 1,25');
    },
  );

  test(
    'el catálogo filtra los descendientes y prioriza favoritos y secuencia',
    () {
      final navigation = CatalogNavigation([
        {'id': 1, 'parent_id': false},
        {
          'id': 2,
          'parent_id': [1, 'Carnes'],
        },
        {
          'id': 3,
          'parent_id': [2, 'Pollo'],
        },
        {'id': 4, 'parent_id': false},
      ], []);
      expect(navigation.children(null).map((row) => row['id']), [1, 4]);
      expect(navigation.children(1).map((row) => row['id']), [2]);
      expect(
        navigation.includes({
          'pos_categ_ids': [3],
        }, 1),
        isTrue,
      );
      expect(
        navigation.includes({
          'pos_categ_ids': [3],
        }, 4),
        isFalse,
      );
      final products = <PosRecord>[
        {'id': 1, 'name': 'A', 'pos_sequence': 20},
        {'id': 2, 'name': 'B', 'pos_sequence': 10},
        {'id': 3, 'name': 'C', 'pos_sequence': 30, 'is_favorite': true},
      ]..sort(comparePosProducts);
      expect(products.map((row) => row['id']), [3, 2, 1]);
    },
  );

  testWidgets(
    'los ajustes explican cómo actualizar si falta el canal de impresión',
    (tester) async {
      final register = Register();
      addTearDown(register.dispose);
      const channel = MethodChannel('flupos/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw MissingPluginException();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: PrinterSettings(register: register)),
        ),
      );
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, ['pairedPrinters']);
      expect(find.text(printerComponentUnavailable), findsOneWidget);
      expect(register.printer, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  test('9000 COP de queso a 23,8 por gramo da 375 g con precisión de 5 g', () {
    final cheese = <String, dynamic>{
      'lst_price': 23.8,
      'uom_id': [15, 'g'],
      'uom_rounding': .001,
    };
    final price = fixture.scaleUnitPrice(cheese);
    expect(price, 24);
    expect(weightForPrice(9000, price, weightPriceStep(cheese, 5)), 375);
    expect(weightPriceStep(cheese, 2), 2);
    expect(
      weightPriceStep({
        'uom_id': [16, 'kg'],
      }, 2),
      .002,
    );
  });

  testWidgets(
    'el ticket directo usa Bluetooth y recurre al código local al vencer un segundo',
    (tester) async {
      final methods = <MethodCall>[];
      const channel = MethodChannel('flupos/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final code = localTicketCode(odooDate(time), 1, 3);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ReceiptPage(
            catalog: Catalog({
              ...fixture.data,
              'name': 'Caja',
              'receipt_company': {'name': 'Tienda', 'vat': '900000123-4'},
            }),
            order: {
              'uuid': 'uuid-local',
              'date_order': odooDate(time),
              'receipt_local_code': code,
              'receipt_customer': {
                'name': 'Cliente de prueba',
                'vat': '101234567',
              },
              'lines': [],
            },
            printer: const {'direct': true, 'address': '00:11:22:33:44:55'},
            preparePrint: (order) async {
              await Future<void>.delayed(const Duration(seconds: 2));
              return {...order, 'pos_reference': 'POS-50'};
            },
          ),
        ),
      );
      await tester.tap(find.text('Imprimir recibo'));
      await tester.pump(const Duration(milliseconds: 999));
      expect(methods, isEmpty);
      await tester.pump(const Duration(milliseconds: 2));
      expect(methods.single.method, 'printDirect');
      final args = methods.single.arguments as Map;
      expect(args['width'], 384);
      final printedLines = args['lines'] as List;
      expect(printedLines.where((line) => line['rule'] == true), hasLength(3));
      expect(
        printedLines.where((line) => line['size'] == 'total').single['text'],
        'Total a pagar',
      );
      expect(
        (args['lines'] as List).map((line) => line['text']),
        containsAll([
          'Cliente: Cliente de prueba',
          'Documento de identidad: 101234567',
          'NIT: 900000123-4',
        ]),
      );
      expect(
        (args['lines'] as List).any((line) => line['text'] == 'Ticket $code'),
        true,
      );
      await tester.pump();
      final notice = find.text('Recibo enviado a la impresora.');
      expect(notice, findsOneWidget);
      expect(tester.getTopLeft(notice).dy, lessThan(100));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(notice, findsNothing);
    },
  );

  for (final failure in ['bluetooth_permission', 'print_error']) {
    testWidgets(
      'un fallo de impresión $failure conserva la venta y permite reintentar',
      (tester) async {
        const channel = MethodChannel('flupos/device');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var failing = true;
        var attempts = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'printDirect') {
            attempts++;
            if (failing) throw PlatformException(code: failure);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final order = paidOrder(
          catalog: fixture,
          quote: fixture.quote({10: 1}, time),
          method: fixture.methods.first,
          time: time,
          uuid: () => 'print-failure-order',
        )..['receipt_local_code'] = 'LOCAL-PRINT-1';
        final saved = jsonEncode(order);
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
            supportedLocales: const [Locale('es')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: ReceiptPage(
              catalog: Catalog({
                ...fixture.data,
                'name': 'Caja de prueba',
                'receipt_company': {'name': 'Tienda de prueba'},
              }),
              order: order,
              printer: const {'direct': true, 'address': '00:11:22:33:44:55'},
            ),
          ),
        );
        await tester.tap(find.text('Imprimir recibo'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(attempts, 1);
        expect(jsonEncode(order), saved);
        expect(
          find.text(
            failure == 'bluetooth_permission'
                ? 'Permite el acceso a dispositivos cercanos.'
                : 'No se pudo enviar el recibo a la impresora Bluetooth.',
          ),
          findsOneWidget,
        );
        expect(find.text('Imprimir recibo'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 4));
        failing = false;
        await tester.tap(find.text('Imprimir recibo'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(attempts, 2);
        expect(jsonEncode(order), saved);
        expect(find.text('Recibo enviado a la impresora.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }

  test(
    'el envío conserva caja y fecha y no reintenta una sesión cerrada',
    () async {
      final order = paidOrder(
        catalog: fixture,
        quote: fixture.quote({10: 1}, time),
        method: fixture.methods.first,
        time: time,
        uuid: () => 'test-order',
      );
      final closed = ClosingOdoo('closed');
      final closing = ClosingOdoo('opened', closeDuringSend: true);
      addTearDown(closed.close);
      addTearDown(closing.close);
      await expectLater(
        closed.send(order, 1, 1),
        throwsA(isA<SessionClosed>()),
      );
      expect(closed.writes, isEmpty);
      await expectLater(
        closing.send(order, 1, 1),
        throwsA(isA<SessionClosed>()),
      );
      expect(closing.writes.single['order']['session_id'], 51);
      expect(
        closing.writes.single['order']['date_order'],
        '2026-11-12 12:00:00',
      );
      expect(
        closing.writes.single['order'].containsKey('receipt_rounding'),
        false,
      );
      expect(
        closing.writes.single['context'].containsKey('current_order_uuid'),
        false,
      );
    },
  );

  test(
    'las líneas rápidas conservan precios independientes al reabrir la orden',
    () {
      final draft = ActiveOrder(
        1,
        items: {10: 1},
        quickItems: [
          const QuickSaleLine(10, 500, 2),
          const QuickSaleLine(10, 700, 3),
        ],
      );
      final restored = ActiveOrder.fromJson(draft.toJson());
      final quote = fixture.quote(
        restored.items,
        time,
        quickItems: restored.quickItems,
      );
      expect(quote.lines.map((line) => line['price_unit']), [1000, 500, 700]);
      expect(quote.lines.map((line) => line['qty']), [1, 2, 3]);
      expect(quote.lines.map((line) => line['price_type']), [
        null,
        'manual',
        'manual',
      ]);
    },
  );

  test(
    'descartar una conciliación elimina sus avisos y conserva el ticket',
    () {
      final register = Register()
        ..history = [
          {
            'blocked': reconciliationDiscarded,
            'remote': null,
            'order': {'receipt_sold_without_session': true},
          },
          {'blocked': 1, 'remote': null},
          {'blocked': 0, 'remote': 'POS/10'},
        ];
      addTearDown(register.dispose);
      expect(register.pending, 1);
      expect(register.reconciliationOrders, isEmpty);
      expect(register.hasUnsentClosedSessionRefunds, isFalse);
      expect(register.history.first['order'], isNotNull);
      register.history.add({'blocked': 2, 'remote': null});
      expect(register.hasUnsentClosedSessionRefunds, isTrue);
      register.catalog = Catalog({...fixture.data, 'session_closed': true});
      expect(register.canSell, true);
    },
  );

  testWidgets('el teclado rápido COP permite ajustar importe y multiplicador', (
    tester,
  ) async {
    QuickSaleLine? line;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                line = await showModalBottomSheet<QuickSaleLine>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => QuickAddSheet(
                    catalog: fixture,
                    product: fixture.products.first,
                    leftHanded: true,
                    symbol: false,
                  ),
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byTooltip('Borrar un dígito')).dx,
      lessThan(tester.getCenter(find.text('1')).dx),
    );
    await tester.tap(find.text('5'));
    await tester.tap(find.text('000'));
    await tester.tap(find.byTooltip('Borrar un dígito'));
    await tester.tap(find.byTooltip('Cantidad'));
    await tester.tap(find.text('3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Borrar precio y cantidad'));
    await tester.pumpAndSettle();
    expect(find.text('COP 0 × 1'), findsOneWidget);
    expect(find.text('×1'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text && widget.semanticsLabel == 'Precio unitario: 0',
      ),
      findsOneWidget,
    );
    expect(find.text('500'), findsNothing);
    await tester.tap(find.byTooltip('Agregar al carrito'));
    await tester.pumpAndSettle();
    expect(line, isNull);
    await tester.tap(find.text('6'));
    await tester.tap(find.text('000'));
    await tester.tap(find.byTooltip('Cantidad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(find.text('COP 6.000 × 2'), findsOneWidget);
    expect(find.text('×2'), findsNothing);
    expect(find.text('COP 12.000'), findsOneWidget);
    await tester.tap(find.byTooltip('Agregar al carrito'));
    await tester.pumpAndSettle();
    expect(line?.price, 6000);
    expect(line?.quantity, 2);
    expect(fixture.quote({}, time, quickItems: [line!]).total, 14280);
  });

  final original = {
    'refund_method': 1,
    'refund_lines': [
      {
        'id': 71,
        'product_id': [10, 'Queso'],
        'full_product_name': 'Queso',
        'product_uom_id': [3, 'kg'],
        'qty': 1.0,
        'refunded_qty': .7,
        'price_unit': 1000.0,
        'discount': 0.0,
        'tax_ids': [51],
        'price_subtotal': 1000.0,
        'price_subtotal_incl': 1190.0,
      },
      {
        'id': 72,
        'product_id': [11, 'Pan'],
        'full_product_name': 'Pan',
        'qty': 3,
        'refunded_qty': 0,
        'price_unit': 500,
        'discount': 0.0,
        'tax_ids': <int>[],
        'price_subtotal': 1500.0,
        'price_subtotal_incl': 1500.0,
      },
    ],
  };

  test(
    'una devolución parcial usa la cantidad pendiente y conserva precios e impuestos',
    () {
      var uuid = 0;
      final refund = cashRefundOrder(
        fixture,
        original,
        14,
        odooDate(time),
        () => '${uuid++}',
        {71: .3},
      );
      final line = (refund['lines'] as List).single[2] as PosRecord;
      expect(line['refunded_orderline_id'], 71);
      expect(line['qty'], -.3);
      expect(line['price_unit'], 1000);
      expect(refund['amount_tax'], -57);
      expect(refund['amount_total'], -357);
      expect(refund['amount_paid'], -350);
      expect(refund['receipt_rounding'], 7);
      expect(
        () => cashRefundQuote(fixture, original, {71: .31}),
        throwsFormatException,
      );
      expect(
        () => cashRefundQuote(fixture, original, {99: 1}),
        throwsFormatException,
      );
    },
  );

  test(
    'la sincronización vuelve a verificar el saldo antes de devolver',
    () async {
      final lines = rows(original['refund_lines']);
      final odoo = RefundOdoo([
        {...lines.first, 'refunded_qty': .8},
        lines.last,
      ]);
      addTearDown(odoo.close);
      var uuid = 0;
      final refund = cashRefundOrder(
        fixture,
        original,
        14,
        odooDate(time),
        () => '${uuid++}',
        {71: .3},
      );
      await expectLater(odoo.send(refund, 1, 1), throwsA(isA<OdooError>()));
      expect(odoo.writes, isEmpty);
      final revised = cashRefundOrder(
        fixture,
        original,
        14,
        odooDate(time),
        () => '${uuid++}',
        {71: .2},
      );
      await expectLater(
        odoo.send(revised, 1, 1),
        throwsA(isA<SessionClosed>()),
      );
      final sentLines = odoo.writes.single['order']['lines'] as List;
      expect(sentLines.single[2]['refunded_orderline_id'], 71);
      expect(sentLines.single[2]['qty'], -.2);
    },
  );

  testWidgets(
    'el selector de devolución impide exceder el saldo y devuelve solo las líneas elegidas',
    (tester) async {
      Map<int, double>? selection;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selection = await Navigator.of(context).push(
                    MaterialPageRoute<Map<int, double>>(
                      builder: (_) => RefundPage(
                        catalog: fixture,
                        original: original,
                        money: fixture.money,
                        reference: 'Ticket 14',
                      ),
                    ),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Ticket 14'), findsOneWidget);
      expect(find.text('Cantidad original · 1 kg'), findsOneWidget);
      expect(find.text('Disponible para devolver · 0,3 kg'), findsOneWidget);
      final confirm = find.widgetWithText(FilledButton, 'Registrar devolución');
      final cheese = find.byKey(const ValueKey('refund-line-71'));
      Finder quantityButton(Finder line, String label) => find.descendant(
        of: line,
        matching: find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == label,
        ),
      );
      final add = quantityButton(cheese, 'Añadir una unidad');
      final remove = quantityButton(cheese, 'Quitar una unidad');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(tester.widget<IconButton>(remove).onPressed, isNull);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byKey(const ValueKey(71)), '0,4');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byKey(const ValueKey(71)), '0,3');
      await tester.pumpAndSettle();
      final bread = find.byKey(const ValueKey('refund-line-72'));
      final addBread = quantityButton(bread, 'Añadir una unidad');
      await tester.ensureVisible(addBread);
      await tester.tap(addBread);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(selection, {71: .3, 72: 1});
    },
  );

  testWidgets(
    'el redondeo llega al recibo en pantalla y al HTML de impresión',
    (tester) async {
      String? html;
      const channel = MethodChannel('flupos/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        html = call.arguments['html'] as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final order =
          paidOrder(
            catalog: fixture,
            quote: fixture.quote({10: 1}, time),
            method: fixture.methods.first,
            time: time,
            uuid: () => 'rounded',
          )..addAll({
            'partner_id': 7,
            'receipt_customer': {'name': 'Cliente de prueba', 'vat': false},
          });
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ReceiptPage(
            catalog: Catalog({
              ...fixture.data,
              'name': 'Caja',
              'receipt_company': {'name': 'Tienda', 'vat': '900000123-4'},
              'customers': [
                {
                  'id': 7,
                  'name': 'Cliente de prueba',
                  'vat': '101234567',
                  'l10n_latam_identification_type_id': [
                    1,
                    'Cédula de ciudadanía',
                  ],
                },
              ],
            }),
            order: order,
          ),
        ),
      );
      expect(find.text('Redondeo'), findsOneWidget);
      expect(find.text('CC: 101234567'), findsOneWidget);
      expect(find.text('COP 10'), findsOneWidget);
      final print = find.text('Imprimir recibo');
      await tester.scrollUntilVisible(
        print,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(print);
      await tester.pump();
      expect(
        html,
        allOf(
          contains('Redondeo'),
          contains('COP 10'),
          contains('COP 1.200'),
          contains('CC: 101234567'),
          contains('NIT: 900000123-4'),
          contains('class="qty"'),
          contains('class="total"'),
        ),
      );
      expect(order['date_order'], '2026-11-12 12:00:00');
    },
  );

  testWidgets('la hora del recibo respeta el formato de Odoo', (tester) async {
    for (final (format, expected) in [
      ('%I:%M:%S %p', '1:05 PM'),
      ('%H:%M:%S', '13:05'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: ReceiptPage(
            catalog: Catalog({
              ...fixture.data,
              'name': 'Caja',
              'receipt_time_format': format,
            }),
            order: {
              'uuid': 'format-test',
              'date_order': odooDate(DateTime(2026, 11, 12, 13, 5)),
              'lines': [],
            },
          ),
        ),
      );
      expect(find.textContaining(expected), findsOneWidget);
    }
  });

  test('el estado del reembolso pertenece al pedido original', () {
    final register = Register()..refundingOrderId = 24;
    addTearDown(register.dispose);
    expect(register.refundStatus(24), 'Procesando reembolso…');
    expect(register.refundStatus(25), isNull);
    register.refundingOrderId = null;
    register.history = [
      {
        'order': {'flu_refund_of': 24},
        'remote': null,
        'blocked': 0,
      },
    ];
    expect(register.refundStatus(24), 'Reembolso pendiente');
    expect(register.hasPendingRefund(24), isTrue);
    register.history.single['remote'] = 'REFUND';
    expect(register.hasPendingRefund(24), isFalse);
  });
  test('el formato y las teclas rápidas se definen por moneda', () {
    expect(CurrencyFormat.forCode('COP').keypad(0), ['0', '00', '000']);
    expect(CurrencyFormat.forCode('EUR').keypad(2), ['0', ',', '']);
    const alternate = CurrencyFormat(
      groupSeparator: ',',
      decimalSeparator: '.',
    );
    expect(alternate.format('1234.50'), '1,234.50');
  });

  testWidgets('las tarjetas distinguen unidades y productos pesables', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Row(
            children: [
              for (final weighted in [false, true])
                SizedBox(
                  width: 150,
                  height: 212,
                  child: ProductTile(
                    name: weighted ? 'Queso' : 'Galleta',
                    image: null,
                    price: 'COP 300',
                    stock: '20',
                    cartQuantity: weighted ? '×0,375' : '×3',
                    weighted: weighted,
                    onTap: () {},
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('×3'), findsOneWidget);
    expect(find.text('×0,375'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Icon && widget.semanticLabel == 'Agregado al carrito',
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Stock 20').first).dy,
      lessThan(
        tester.getTopLeft(find.byType(ProductImagePlaceholder).first).dy,
      ),
    );
  });
  test('una orden local conserva el cliente y la cantidad fraccionaria', () {
    final order = ActiveOrder(7, customerId: 11, items: {10: .375});
    final restored = ActiveOrder.fromJson(order.toJson());
    expect(restored.id, 7);
    expect(restored.customerId, 11);
    expect(restored.items, {10: .375});
    expect(fixture.quote(restored.items, time).lines.single['qty'], .375);
  });

  test('el precio total se convierte al incremento de la unidad pesable', () {
    expect(weightForPrice(8900, 23800, .005), closeTo(.375, .000001));
    expect(weightForPrice(8900, 23.8, 5), closeTo(375, .000001));
    expect(() => weightForPrice(8900, 0, .005), throwsFormatException);
  });
  test(
    'aplica la tarifa por cantidad, el impuesto y el redondeo de efectivo',
    () {
      expect(fixture.unitPrice(fixture.products.single, 1, time), 1000);
      final quote = fixture.quote({10: 2}, time);
      expect(quote.net, 2000);
      expect(quote.tax, 380);
      expect(fixture.payable(quote, fixture.methods.first), 2400);
      expect(fixture.payable(quote, fixture.methods.last), 2380);
    },
  );

  test('el pedido conserva el precio cobrado al cambiar el catálogo', () {
    final quote = fixture.quote({10: 1}, time);
    var next = 0;
    final order = paidOrder(
      catalog: fixture,
      quote: quote,
      method: fixture.methods.first,
      time: time,
      uuid: () => 'test-${++next}',
      customer: 7,
    );
    final updated = Catalog({
      ...fixture.data,
      'products': [
        {...fixture.products.single, 'lst_price': 1500},
      ],
    });
    expect(updated.quote({10: 1}, time).total, 1785);
    expect(order['amount_total'], 1190);
    expect(order['amount_paid'], 1200);
    expect(order['partner_id'], 7);
    expect(order['uuid'], 'test-1');
    final line = (order['lines'] as List).single[2] as PosRecord;
    final payment = (order['payment_ids'] as List).single[2] as PosRecord;
    expect(line['price_unit'], 1000);
    expect(line['uuid'], 'test-2');
    expect(payment['uuid'], 'test-3');
  });

  testWidgets(
    'la confirmación muestra el pago y deja las acciones a la vista',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ReceiptPage(
            catalog: Catalog({...fixture.data, 'name': 'Caja de prueba'}),
            order: {
              'uuid': 'ticket-1',
              'date_order': '2026-11-12 12:00:00',
              'amount_paid': 2400,
              'amount_total': 2400,
              'amount_return': 600,
              'lines': [],
            },
            confirmation: true,
            cashPayment: true,
            onNewOrder: () {},
          ),
        ),
      );
      final heading = find.text('Cambio a entregar');
      final received = find.text('Efectivo recibido: COP 3.000');
      final due = find.text('Total a pagar: COP 2.400');
      final amount = find.text('COP 600').first;
      final printButton = find.text('Imprimir recibo');
      final newOrder = find.text('Nueva orden');
      final receipt = find.text('Ticket ticket-1');
      final newOrderStyle = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Nueva orden'),
          )
          .style!;
      expect(
        newOrderStyle.backgroundColor?.resolve({}),
        const Color(0xFF2455A4),
      );
      expect(newOrderStyle.foregroundColor?.resolve({}), Colors.white);
      expect(heading, findsOneWidget);
      expect(received.hitTestable(), findsOneWidget);
      expect(due.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(due).dy,
        greaterThan(tester.getBottomLeft(find.text('Venta guardada')).dy),
      );
      expect(
        tester.getBottomLeft(due).dy,
        lessThan(tester.getTopLeft(received).dy),
      );
      expect(
        tester.getBottomLeft(received).dy,
        lessThan(tester.getTopLeft(heading).dy),
      );
      for (final action in [printButton, newOrder]) {
        expect(action.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(action).dy,
          greaterThan(tester.getBottomLeft(amount).dy),
        );
        expect(
          tester.getBottomLeft(action).dy,
          lessThan(tester.getTopLeft(receipt).dy),
        );
      }
      expect(
        tester.widget<Text>(amount).style!.fontSize,
        greaterThanOrEqualTo(40),
      );
    },
  );

  testWidgets('el selector de pago recalcula el importe antes de confirmar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: PaymentPage(
            catalog: fixture,
            quote: fixture.quote({10: 2}, time),
          ),
        ),
      ),
    );
    expect(find.text('COP 2.400'), findsNWidgets(3));
    await tester.ensureVisible(find.text('3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3'));
    await tester.pump();
    expect(find.text('COP 3'), findsWidgets);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirmar cobro'),
          )
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(find.text('000'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('000'));
    await tester.pump();
    expect(find.text('Cambio · COP 600'), findsOneWidget);
    await tester.ensureVisible(find.text('C'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C'));
    await tester.pump();
    expect(find.text('COP 0'), findsWidgets);
    final dropdown = find.byType(DropdownButtonFormField<int>);
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tarjeta').last);
    await tester.pumpAndSettle();
    expect(find.text('COP 2.380'), findsWidgets);
    expect(find.text('Confirmar cobro'), findsOneWidget);
  });
}
