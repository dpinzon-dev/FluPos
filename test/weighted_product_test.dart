import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Register extends Register {
  @override
  void setWeight(int id, double weight, {bool preserveMinimum = false}) {
    cart[id] = weight;
    notifyListeners();
  }
}

void main() {
  for (final (unit, byPrice, kilo) in [('kg', false, 1), ('g', true, 1000)]) {
    testWidgets('agrega un kilo con cero en $unit', (tester) async {
      final register = _Register()
        ..weightByPrice = byPrice
        ..catalog = Catalog({
          'config': 1,
          'session': 1,
          'name': 'Caja',
          'currency': 'COP',
          'decimals': 0,
          'precision': 1,
          'categories': [],
          'rules': [],
          'products': [
            {
              'id': 10,
              'display_name': 'Queso',
              'uom_id': [1, unit],
              'uom_rounding': unit == 'kg' ? .001 : 1,
              'lst_price': unit == 'kg' ? 20000 : 20,
              'to_weight': true,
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
      final accept = find.widgetWithText(FilledButton, 'Aceptar');
      Finder key(String text) => find.descendant(
        of: find.byType(NumericKeypad),
        matching: find.text(text),
      );
      Future<void> openWeight() async {
        await tester.tap(find.text('Queso'));
        await tester.pumpAndSettle();
      }

      Future<void> confirm() async {
        await tester.tap(accept);
        await tester.pumpAndSettle();
      }

      await openWeight();
      expect(
        find.text('${unit == 'kg' ? '1' : '1.000'} $unit · COP 20.000'),
        findsOneWidget,
      );
      await confirm();
      expect(register.cart[10], kilo);

      await openWeight();
      await tester.tap(key('0'));
      await tester.pumpAndSettle();
      await confirm();
      expect(register.cart[10], kilo * 2);

      await openWeight();
      for (final digit in byPrice ? ['5', '000'] : [',', '2', '5']) {
        await tester.tap(key(digit));
      }
      await tester.pumpAndSettle();
      await confirm();
      expect(register.cart[10], kilo * 2.25);
    });
  }
}
