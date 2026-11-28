import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';

class _SearchRegister extends Register {
  _SearchRegister() {
    catalog = Catalog({
      'config': 1,
      'session': 2,
      'company': 1,
      'name': 'Caja',
      'currency': 'COP',
      'decimals': 0,
      'precision': 1,
      'categories': [],
      'customers': [],
      'rules': [],
      'methods': [],
      'products': [
        {
          'id': 1,
          'display_name': 'Arroz blanco 500 g',
          'lst_price': 5000,
          'unsupported': false,
          'pos_categ_ids': [],
        },
        {
          'id': 2,
          'display_name': 'Arroz blanco 250 g',
          'lst_price': 2500,
          'unsupported': false,
          'pos_categ_ids': [],
        },
      ],
    });
  }
  final selected = <int>[];
  @override
  void quantity(int id, int delta) {
    selected.add(id);
  }
}

void main() {
  testWidgets(
    'las sugerencias se identifican y nunca agregan automáticamente un producto',
    (tester) async {
      final register = _SearchRegister();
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
      await tester.enterText(search, 'aroz 500');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Coincidencias aproximadas. Verifica el producto antes de agregarlo.',
        ),
        findsOneWidget,
      );
      expect(find.text('Arroz blanco 500 g'), findsOneWidget);
      expect(find.text('Arroz blanco 250 g'), findsNothing);
      expect(register.selected, isEmpty);
      await tester.tap(find.text('Arroz blanco 500 g'));
      expect(register.selected, [1]);
      await tester.enterText(search, '500 arroz');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Coincidencias aproximadas. Verifica el producto antes de agregarlo.',
        ),
        findsNothing,
      );
      expect(find.text('Arroz blanco 500 g'), findsOneWidget);
    },
  );
}
