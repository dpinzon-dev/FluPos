import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/checkout/receipt_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

final catalog = Catalog({
  'config': 1,
  'session': 1,
  'name': 'Caja',
  'currency': 'COP',
  'decimals': 0,
  'precision': 1,
  'products': [
    {
      'id': 10,
      'display_name': 'Queso',
      'uom_id': [1, 'kg'],
      'uom_rounding': .001,
    },
  ],
});

final order = <String, dynamic>{
  'uuid': 'weighted-receipt',
  'date_order': '2026-12-11 12:00:00',
  'amount_total': 9006,
  'amount_paid': 9006,
  'amount_return': 0,
  'lines': [
    [
      0,
      0,
      {
        'product_id': 10,
        'qty': .5700000000000001,
        'full_product_name': 'Queso',
        'price_unit': 15800,
        'price_subtotal_incl': 9006,
      },
    ],
  ],
};

Widget receipt({Map<String, dynamic> printer = const {}}) => MaterialApp(
  locale: const Locale('es'),
  supportedLocales: const [Locale('es')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: ReceiptPage(catalog: catalog, order: order, printer: printer),
);

void main() {
  test(
    'price-to-weight removes binary tails and retains the weighing step',
    () {
      expect(weightForPrice(9006, 15800, .005), .57);
      expect(weightForPrice(9006, 15800, .005).toString(), '0.57');
      expect(weightForPrice(9000, 24000, .005), .375);
      expect(weightForPrice(1, 24000, .005), .005);
      expect(weightForPrice(9000, 24, 5), 375);
      expect(roundQuantity(.5700000000000001, .001).toString(), '0.57');
    },
  );

  test(
    'quantity display follows Odoo unit precision independently of money',
    () {
      for (final (step, quantity, expected) in [
        (.001, .5700000000000001, '0,57'),
        (.001, 1.2850000000000001, '1,285'),
        (.01, 1.2850000000000001, '1,29'),
        (.00001, .12345000000000001, '0,12345'),
        (1, 375.0, '375'),
        (.001, -.5700000000000001, '-0,57'),
        (.001, -.00001, '0'),
      ]) {
        expect(
          catalog.formatQuantity(quantity, product: {'uom_rounding': step}),
          expected,
        );
      }
    },
  );

  test('old or missing products have a bounded six-decimal fallback', () {
    expect(catalog.formatQuantity(.5700000000000001), '0,57');
    expect(catalog.formatQuantity(.123456789123), '0,123457');
    expect(catalog.formatQuantity(10), '10');
    expect(catalog.formatQuantity(.57, product: {'uom_rounding': 0}), '0,57');
  });

  for (final direct in [false, true]) {
    testWidgets(
      'old receipt is clean on screen and ${direct ? 'Bluetooth' : 'HTML'}',
      (tester) async {
        final calls = <MethodCall>[];
        const channel = MethodChannel('flupos/device');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
          receipt(
            printer: direct ? {'direct': true, 'address': 'printer'} : {},
          ),
        );
        expect(find.text('0,57'), findsOneWidget);
        expect(find.textContaining('5700000000000001'), findsNothing);
        await tester.tap(find.byIcon(Icons.print_outlined));
        await tester.pumpAndSettle();
        final call = calls.single;
        expect(call.method, direct ? 'printDirect' : 'print');
        if (direct) {
          final lines = (call.arguments['lines'] as List).cast<Map>();
          expect(
            lines.singleWhere((line) => line['text'] == 'Queso')['qty'],
            '0,57',
          );
        } else {
          final html = call.arguments['html'] as String;
          expect(html, contains('class="qty">0,57</td>'));
          expect(html, isNot(contains('5700000000000001')));
        }
        expect(order['lines'][0][2]['qty'], .5700000000000001);
        expect(order['amount_total'], 9006);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }
}
