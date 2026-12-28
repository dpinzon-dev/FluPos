import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'search selects All after a category or subcategory is selected',
    (tester) async {
      final register = Register()
        ..catalog = Catalog({
          'config': 1,
          'session': 1,
          'name': 'Caja',
          'currency': 'COP',
          'decimals': 0,
          'precision': 1,
          'rules': [],
          'customers': [],
          'methods': [],
          'categories': [
            {'id': 1, 'name': 'Carnes', 'parent_id': false},
            {'id': 2, 'name': 'Bebidas', 'parent_id': false},
            {
              'id': 3,
              'name': 'Cerdo',
              'parent_id': [1, 'Carnes'],
            },
          ],
          'products': [
            {
              'id': 10,
              'display_name': 'Mortadela',
              'lst_price': 5000,
              'pos_categ_ids': [3],
              'unsupported': false,
            },
            {
              'id': 20,
              'display_name': 'Agua',
              'lst_price': 2000,
              'pos_categ_ids': [2],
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
      Finder category(String name) => find.widgetWithText(ChoiceChip, name);
      final search = find.widgetWithText(
        TextField,
        'Buscar por nombre, referencia o código',
      );
      Future<void> select(String name) async {
        await tester.tap(category(name));
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(category(name)).selected, isTrue);
      }

      await select('Bebidas');
      expect(find.text('Mortadela'), findsNothing);
      await tester.enterText(search, 'mortadela');
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(category('Todos')).selected, isTrue);
      expect(find.text('Mortadela'), findsOneWidget);

      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pumpAndSettle();
      expect(find.text('Mortadela'), findsOneWidget);
      expect(find.text('Agua'), findsOneWidget);

      await select('Carnes');
      await select('Cerdo');
      expect(find.text('Agua'), findsNothing);
      await tester.enterText(search, 'agua');
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(category('Todos')).selected, isTrue);
      expect(find.text('Agua'), findsOneWidget);

      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pumpAndSettle();
      await select('Bebidas');
      expect(find.text('Agua'), findsOneWidget);
      expect(find.text('Mortadela'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
