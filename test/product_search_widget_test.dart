import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';

class _SearchRegister extends Register {
  _SearchRegister([List<PosRecord>? products]) {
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
    if (products != null) catalog!.data['products'] = products;
  }
  final selected = <int>[];
  @override
  void quantity(int id, int delta) {
    selected.add(id);
  }
}

void main() {
  Widget app(Register register, {String language = 'es'}) => MaterialApp(
    locale: Locale(language),
    supportedLocales: const [Locale('es'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: SalePage(register: register),
  );
  Finder searchField() =>
      find.widgetWithText(TextField, 'Buscar por nombre, referencia o código');
  testWidgets(
    'tocar una sugerencia corrige la búsqueda y no agrega productos',
    (tester) async {
      final register = _SearchRegister();
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register));
      await tester.enterText(searchField(), 'aroz 500');
      await tester.pumpAndSettle();
      expect(find.text('¿Quisiste decir…?'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'Arroz 500'), findsOneWidget);
      expect(find.text('Arroz blanco 500 g'), findsNothing);
      expect(register.selected, isEmpty);
      await tester.tap(find.widgetWithText(ActionChip, 'Arroz 500'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(searchField()).controller!.text,
        'arroz 500',
      );
      expect(find.text('Arroz blanco 500 g'), findsOneWidget);
      expect(find.text('Arroz blanco 250 g'), findsNothing);
      expect(register.selected, isEmpty);
      await tester.tap(find.text('Arroz blanco 500 g'));
      expect(register.selected, [1]);
      await tester.enterText(searchField(), '500 arroz');
      await tester.pumpAndSettle();
      expect(find.text('¿Quisiste decir…?'), findsNothing);
      expect(find.text('Arroz blanco 500 g'), findsOneWidget);
      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(searchField()).controller!.text, isEmpty);
      expect(find.text('Arroz blanco 250 g'), findsOneWidget);
    },
  );
  testWidgets(
    'las coincidencias normales conviven con el consejo de otra palabra',
    (tester) async {
      final register = _SearchRegister([
        {'id': 1, 'display_name': 'Cuajada fresca', 'pos_categ_ids': []},
        {
          'id': 2,
          'display_name': 'Producto Quajada especial',
          'pos_categ_ids': [],
        },
      ]);
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register));
      await tester.enterText(searchField(), 'quajada');
      await tester.pumpAndSettle();
      expect(find.text('Producto Quajada especial'), findsOneWidget);
      expect(find.text('Cuajada fresca'), findsNothing);
      await tester.tap(find.widgetWithText(ActionChip, 'Cuajada'));
      await tester.pumpAndSettle();
      expect(find.text('Cuajada fresca'), findsOneWidget);
      expect(register.selected, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Anís se sugiere una vez y los consejos tienen traducción al inglés',
    (tester) async {
      final register = _SearchRegister([
        {'id': 1, 'display_name': 'Anís 500 g', 'pos_categ_ids': []},
        {'id': 2, 'display_name': 'Anís 250 g', 'pos_categ_ids': []},
      ]);
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register, language: 'en'));
      final search = find.byType(TextField);
      await tester.enterText(search, 'ais');
      await tester.pumpAndSettle();
      expect(find.text('Did you mean…?'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'Anís'), findsOneWidget);
      await tester.tap(find.widgetWithText(ActionChip, 'Anís'));
      await tester.pumpAndSettle();
      expect(find.text('Anís 500 g'), findsOneWidget);
      expect(find.text('Anís 250 g'), findsOneWidget);
      expect(register.selected, isEmpty);
    },
  );
  testWidgets('una sugerencia larga cabe en una pantalla de teléfono', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final register = _SearchRegister([
      {
        'id': 1,
        'display_name':
            'Cuajada artesanal fresca sabor natural para cocinar en casa',
        'pos_categ_ids': [],
      },
    ]);
    addTearDown(register.dispose);
    await tester.pumpWidget(app(register));
    await tester.enterText(
      searchField(),
      'quajada artesanal fresca sabor natural para cocinar en casa',
    );
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(ActionChip));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(searchField()).controller!.text,
      'cuajada artesanal fresca sabor natural para cocinar en casa',
    );
    expect(register.selected, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
