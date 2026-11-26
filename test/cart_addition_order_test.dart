import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  test('recupera órdenes antiguas sin secuencia ni último escaneo', () {
    final old = ActiveOrder.fromJson({
      'id': 1,
      'items': {'2': 1, '1': 1},
      'quick_items': [
        {'product': 3, 'price': 2000, 'qty': 1},
      ],
    });
    expect(old.orderedLineKeys, ['product:2', 'product:1', 'quick:0']);
    expect(old.lastScannedProductId, isNull);
  });

  testWidgets(
    'intercala líneas, conserva la secuencia al editar y recuerda cada orden',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      databaseFactory = databaseFactorySqflitePlugin;
      addTearDown(() => databaseFactory = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.tekartik.sqflite');
      String? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return 'D:/flupos-addition-order-test';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            return call.arguments['sql'] == 'PRAGMA user_version'
                ? <PosRecord>[
                    {'user_version': 12},
                  ]
                : <PosRecord>[];
          case 'insert':
            if ((call.arguments['sql'] as String).contains('active_orders')) {
              saved = (call.arguments['arguments'] as List)
                  .whereType<String>()
                  .last;
            }
            return 1;
          case 'execute':
            return call.arguments['inTransaction'] == true
                ? {'transactionId': 1}
                : null;
          default:
            throw StateError('Unexpected database call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final register = Register();
      addTearDown(register.dispose);
      await register.open();
      final products = <PosRecord>[
        {'id': 1, 'display_name': 'Leche', 'lst_price': 1000},
        {'id': 2, 'display_name': 'Pan', 'lst_price': 500},
        {'id': 3, 'display_name': 'Sin registro', 'lst_price': 0},
      ];
      register.catalog = Catalog({
        'config': 1,
        'session': 2,
        'company': 1,
        'name': 'Caja',
        'currency': 'COP',
        'decimals': 0,
        'precision': 1,
        'categories': [],
        'can_set_price': true,
        'rules': [],
        'products': products,
        'methods': [
          {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
        ],
      });
      await register.saveSettings(quickProduct: products[2]);
      register.addQuickItem(const QuickSaleLine(3, 2000, 1));
      register.quantity(1, 1);
      register.addQuickItem(const QuickSaleLine(3, 3000, 1));
      register.quantity(2, 1);
      expect(register.activeOrder.orderedLineKeys, [
        'quick:0',
        'product:1',
        'quick:1',
        'product:2',
      ]);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ListenableBuilder(
            listenable: register,
            builder: (_, _) => SalePage(register: register),
          ),
        ),
      );
      await tester.tap(find.text('Ver carrito'));
      await tester.pumpAndSettle();
      final positions = [
        find.text('Sin registro').first,
        find.text('Leche'),
        find.text('Sin registro').last,
        find.text('Pan'),
      ].map((finder) => tester.getTopLeft(finder).dy).toList();
      expect(positions, orderedEquals([...positions]..sort()));
      register.quickQuantity(register.quickItems.first, 1);
      register.removeQuickItem(register.quickItems.first);
      register.addScannedProduct(products[1]);
      expect(register.activeOrder.orderedLineKeys, [
        'product:1',
        'quick:0',
        'product:2',
      ]);
      final first = register.activeOrder;
      register.newOrder();
      expect(register.lastScannedProduct, isNull);
      register.addScannedProduct(products[0]);
      expect(register.lastScannedProduct!['id'], 1);
      register.switchOrder(first.id);
      expect(register.lastScannedProduct!['id'], 2);
      await tester.pumpAndSettle();
      final stored = (jsonDecode(saved!) as PosRecord)['orders'] as List;
      final restored = ActiveOrder.fromJson(stored.first as PosRecord);
      expect(restored.orderedLineKeys, first.orderedLineKeys);
      expect(restored.lastScannedProductId, 2);
      register.removeProduct(1);
      register.quantity(1, 1);
      expect(register.activeOrder.orderedLineKeys, [
        'quick:0',
        'product:2',
        'product:1',
      ]);
      await tester.pumpAndSettle();
    },
  );
}
