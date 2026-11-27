import 'dart:convert';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flu_pos/presentation/catalog/last_scanned_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  for (final (unit, initial, kilogram) in [
    ('kg', .6, 1.0),
    ('g', 600.0, 1000.0),
    ('kg', 2.0, 1.0),
  ]) {
    testWidgets('suma kilos y respeta el mínimo de $initial $unit al restar', (
      tester,
    ) async {
      databaseFactory = databaseFactorySqflitePlugin;
      addTearDown(() => databaseFactory = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.tekartik.sqflite');
      String? savedDrafts;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return 'D:/flupos-weighted-cart-$unit-$initial';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            if (call.arguments['sql'] == 'PRAGMA user_version') {
              return [
                  {'user_version': 13},
              ];
            }
            return <PosRecord>[];
          case 'insert':
            expect(call.arguments['sql'], contains('active_orders'));
            savedDrafts = (call.arguments['arguments'] as List)
                .whereType<String>()
                .last;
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
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final register = Register();
      addTearDown(register.dispose);
      await register.open();
      register.catalog = Catalog({
        'config': 1,
        'session': 1,
        'name': 'Caja',
        'currency': 'COP',
        'decimals': 0,
        'precision': 1,
        'categories': [],
        'rules': [],
        'methods': [
          {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
        ],
        'products': [
          {
            'id': 10,
            'display_name': 'Champiñones',
            'uom_id': [1, unit],
            'lst_price': unit == 'kg' ? 23000 : 23,
            'to_weight': true,
          },
        ],
      });
      register.showCartImages = true;
      register.setWeight(10, initial);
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
      final plus = find.byTooltip('Sumar 1 kg');
      final minus = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Restar 1 kg',
      );
      final minimum = initial;
      expect(
        tester.getCenter(plus).dy,
        greaterThan(
          tester
              .getCenter(
                find.text(register.money(initial / kilogram * 23000)).first,
              )
              .dy,
        ),
      );
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(register.cart[10], closeTo(initial + kilogram, .000001));
      expect(register.minimumWeight(10), minimum);
      final snapshot = jsonDecode(savedDrafts!) as PosRecord;
      final restored = ActiveOrder.fromJson(
        (snapshot['orders'] as List).single as PosRecord,
      );
      register.activeOrders = [restored];
      expect(restored.minimumWeights[10], minimum);
      await tester.tap(minus);
      await tester.pumpAndSettle();
      expect(register.cart[10], initial);
      expect(register.cart[10], minimum);
      expect(tester.widget<IconButton>(minus).onPressed, isNull);
      register.changeWeight(10, -1);
      expect(register.cart[10], minimum);
      register.setWeight(10, .4 * kilogram);
      expect(register.minimumWeight(10), .4 * kilogram);
      register.removeProduct(10);
      expect(register.activeOrder.minimumWeights, isEmpty);
      await tester.pumpAndSettle();
      register.addScannedProduct(
        register.catalog!.products.single,
        weight: initial,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: register,
              builder: (_, _) => LastScannedCard(register: register),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sumar 1 kg'));
      await tester.pumpAndSettle();
      expect(register.cart[10], closeTo(initial + kilogram, .000001));
      await tester.tap(find.byTooltip('Restar 1 kg'));
      await tester.pumpAndSettle();
      expect(register.cart[10], minimum);
      expect(tester.widget<IconButton>(minus).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
