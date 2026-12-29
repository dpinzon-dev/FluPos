import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _DiscountRegister extends Register {
  double? selectedDiscount;

  @override
  Future<void> changeDiscount(
    Catalog snapshot,
    ActiveOrder draft,
    double value, {
    int? productId,
    QuickSaleLine? quickItem,
  }) async {
    selectedDiscount = value;
    draft.discounts.remove(productId);
    notifyListeners();
  }
}

void main() {
  final catalog = Catalog({
    'config': 1,
    'session': 1,
    'company': 1,
    'name': 'Caja',
    'currency': 'COP',
    'decimals': 2,
    'precision': .01,
    'rules': [],
    'methods': [
      {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
    ],
    'categories': [],
    'products': [
      {'id': 10, 'display_name': 'Queso', 'lst_price': 1000},
    ],
  });

  test(
    'oculta decimales de COP al mostrar importes y conserva la precisión',
    () {
      final hidden = Catalog({...catalog.data, 'hide_cop_decimals': true});
      expect(catalog.money(1234.56), 'COP 1.234,56');
      expect(hidden.money(1234.56), 'COP 1.235');
      expect(hidden.precision, .01);
      final quote = hidden.quote(
        {10: 1},
        DateTime(2026),
        manualPrices: {10: 1234.56},
      );
      expect(quote.total, 1234.56);
      final euro = Catalog({...hidden.data, 'currency': 'EUR'});
      expect(euro.money(1234.56), 'EUR 1.234,56');
    },
  );

  testWidgets(
    'C permite confirmar cero para quitar un descuento en el carrito',
    (tester) async {
      final register = _DiscountRegister()
        ..catalog = catalog
        ..activeOrders = [
          ActiveOrder(1, items: {10: 2}, discounts: {10: 10}),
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
      await tester.tap(find.text('Descuento · 10%'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'C'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Aceptar'));
      await tester.pumpAndSettle();
      expect(register.selectedDiscount, 0);
      expect(register.activeOrder.discounts, isEmpty);
      expect(find.byType(NumericEntrySheet), findsNothing);
    },
  );

  testWidgets(
    'la imagen del carrito es opcional y queda junto al precio unitario',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final register = Register()
        ..catalog = catalog
        ..activeOrders = [
          ActiveOrder(1, items: {10: 2}),
        ];
      addTearDown(register.dispose);
      Future<void> render() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
            supportedLocales: const [Locale('es')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: SalePage(
              key: ValueKey(register.showCartImages),
              register: register,
            ),
          ),
        );
        await tester.tap(find.text('Ver carrito'));
        await tester.pumpAndSettle();
      }

      expect(register.showCartImages, isFalse);
      expect(register.showCategoryImages, isFalse);
      await render();
      expect(find.byType(ProductImagePlaceholder), findsNothing);
      register.showCartImages = true;
      await render();
      final image = find.byType(ProductImagePlaceholder);
      final unit = find.text('Und. COP 1.000,00 × 2');
      final total = find.text('COP 2.000,00').first;
      expect(
        tester.getTopLeft(image).dy,
        greaterThan(tester.getBottomLeft(find.text('Queso')).dy),
      );
      expect(tester.getCenter(image).dx, lessThan(tester.getCenter(unit).dx));
      expect(tester.getCenter(unit).dx, lessThan(tester.getCenter(total).dx));
      expect(tester.takeException(), isNull);
    },
  );
}
