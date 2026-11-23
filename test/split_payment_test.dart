import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/checkout/payment_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Odoo extends Odoo {
  _Odoo() : super('http://localhost', 'test', 'test');
  PosRecord? saved;
  PosRecord? wire;
  int writes = 0;
  bool corruptPayment = false;

  @override
  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) async {
    if (model == 'pos.order' && method == 'search_read') {
      return [if (saved != null) saved];
    }
    if (model == 'pos.order' && method == 'sync_flupos_order') {
      writes++;
      wire = args['order'] as PosRecord;
      saved = {
        ...wire!,
        'name': 'Caja/001',
        'pos_reference': 'POS-001',
        'config_id': [1, 'Caja'],
        'session_id': [51, 'Sesión'],
        'amount_return': -number(wire!['amount_return']),
        'lines': <int>[],
        'payment_ids': <int>[],
      };
      return {};
    }
    if (model == 'pos.order.line') return <PosRecord>[];
    if (model == 'pos.payment') {
      final parts = (wire!['payment_ids'] as List)
          .map((command) => command[2] as PosRecord)
          .toList();
      return [
        for (var i = 0; i < parts.length; i++)
          {
            ...parts[i],
            'payment_method_id': [parts[i]['payment_method_id'], 'Método'],
            'amount':
                number(parts[i]['amount']) + (corruptPayment && i == 1 ? 1 : 0),
            'is_change': false,
          },
        if (number(wire!['amount_return']) != 0)
          {
            'amount': wire!['amount_return'],
            'is_change': true,
            'payment_method_id': [1, 'Efectivo'],
          },
      ];
    }
    throw StateError('Unexpected RPC: $model.$method');
  }
}

void main() {
  final catalog = Catalog({
    'config': 1,
    'session': 51,
    'company': 1,
    'currency': 'COP',
    'decimals': 0,
    'precision': 1,
    'cash_only': true,
    'rounding': {'rounding': 50, 'rounding_method': 'HALF-UP'},
    'methods': [
      {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
      {'id': 2, 'name': 'Banco', 'type': 'bank'},
    ],
  });
  final quote = Quote([], 10015, 0);

  test(
    'el redondeo se aplica al saldo en efectivo y conserva ambos pagos',
    () async {
      var sequence = 0;
      final order = paidOrder(
        catalog: catalog,
        quote: quote,
        method: catalog.methods.first,
        time: DateTime.utc(2026, 11, 22, 12),
        uuid: () => 'uuid-${++sequence}',
        payments: [
          (method: catalog.methods[1], amount: 3005),
          (method: catalog.methods[0], amount: 8000),
        ],
      );
      expect(order['amount_total'], 10015);
      expect(order['amount_paid'], 10005);
      expect(order['amount_return'], 1000);
      expect(order['receipt_rounding'], -10);
      expect(
        (order['payment_ids'] as List).map((command) => command[2]['amount']),
        [3005, 8000],
      );
      final odoo = _Odoo();
      addTearDown(odoo.close);
      await odoo.send(order, 1, 1, knownSessionState: 'opened');
      expect(odoo.wire!.containsKey('receipt_payments'), isFalse);
      expect(odoo.writes, 1);
      odoo.corruptPayment = true;
      await expectLater(
        odoo.send(order, 1, 1, knownSessionState: 'opened'),
        throwsA(isA<OdooError>()),
      );
      expect(odoo.writes, 1);
    },
  );

  test(
    'rechaza pagos insuficientes y exceso de banco y permite el pago digital exacto',
    () {
      expect(
        PaymentSummary(catalog, quote, [
          (method: catalog.methods[0], amount: 1000),
          (method: catalog.methods[1], amount: 2000),
        ]).valid,
        isFalse,
      );
      expect(
        PaymentSummary(catalog, quote, [
          (method: catalog.methods[1], amount: 11000),
        ]).valid,
        isFalse,
      );
      final digital = PaymentSummary(catalog, quote, [
        (method: catalog.methods[1], amount: 10015),
      ]);
      expect(digital.valid, isTrue);
      expect(digital.adjustment, 0);
    },
  );

  testWidgets(
    'reparte banco y efectivo en su propia pantalla y calcula el cambio',
    (tester) async {
      List<PaymentPart>? result;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<List<PaymentPart>>(
                    MaterialPageRoute(
                      builder: (_) => PaymentPage(
                        catalog: catalog,
                        quote: Quote([], 10000, 0),
                      ),
                    ),
                  );
                },
                child: const Text('Cobrar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Cobrar'));
      await tester.pumpAndSettle();
      final dropdown = find.byType(DropdownButtonFormField<int>);
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Banco').last);
      await tester.pumpAndSettle();
      Future<void> enter(List<String> keys) async {
        for (final key in keys) {
          final button = find.descendant(
            of: find.byType(NumericKeypad),
            matching: find.text(key),
          );
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }
      }

      await enter(['3', '000']);
      final confirm = find.widgetWithText(FilledButton, 'Confirmar cobro');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      final add = find.widgetWithText(TextButton, 'Agregar método de pago');
      await tester.scrollUntilVisible(add, -200);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Efectivo').last);
      await tester.pumpAndSettle();
      await enter(['1', '0', '000']);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(result!.map((p) => p.method['type']), ['bank', 'cash']);
      expect(result!.map((p) => p.amount), [3000, 10000]);
      expect(
        PaymentSummary(catalog, Quote([], 10000, 0), result!).change,
        3000,
      );
    },
  );

  testWidgets(
    'el saldo propuesto al banco conserva la parte exacta tras un abono en efectivo',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: PaymentPage(catalog: catalog, quote: quote),
        ),
      );
      for (final value in ['5', '000']) {
        final key = find.descendant(
          of: find.byType(NumericKeypad),
          matching: find.text(value),
        );
        await tester.ensureVisible(key);
        await tester.pumpAndSettle();
        await tester.tap(key);
        await tester.pumpAndSettle();
      }
      final add = find.widgetWithText(TextButton, 'Agregar método de pago');
      await tester.scrollUntilVisible(add, -200);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Banco').last);
      await tester.pumpAndSettle();
      final selected = find.byKey(const ValueKey('payment-1'));
      await tester.scrollUntilVisible(selected, -200);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: selected, matching: find.text('COP 5.015')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar cobro'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );
}
