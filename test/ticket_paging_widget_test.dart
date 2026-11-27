import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/local_tickets.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/sale_page.dart';

class _PagedRegister extends Register {
  _PagedRegister() {
    catalog = Catalog({
      'config': 7,
      'name': 'Caja',
      'currency': 'COP',
      'decimals': 0,
      'products': [],
      'categories': [],
      'customers': [],
      'methods': [],
      'rules': [],
    });
  }
  int calls = 0;
  bool fail = false;
  final queries = <String>[];
  @override
  Future<TicketPage> ticketPage({
    String query = '',
    bool reconcile = false,
    TicketCursor? before,
  }) async {
    calls++;
    queries.add(query);
    if (fail) throw StateError('Temporary read error');
    final last = before?.sequence ?? 120;
    final ids = query.isEmpty
        ? [for (var i = last; i > last - 50 && i > 0; i--) i]
        : [1];
    final rows = [
      for (final i in ids)
        <String, dynamic>{
          'uuid': 'ticket-$i',
          'remote': 'POS/$i',
          'blocked': 0,
          'date': '2026-11-27 12:00:00',
          'order': {
            'receipt_local_code': i == 1 ? 'OLD-LAST' : 'LOCAL-$i',
            'amount_paid': 1000,
            'lines': [],
          },
        },
    ];
    return TicketPage(
      rows,
      TicketCursor('2026-11-27 12:00:00', ids.last - 1),
      query.isEmpty && ids.last > 1,
    );
  }
}

Widget _app(Register register) => MaterialApp(
  locale: const Locale('es'),
  supportedLocales: const [Locale('es')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: SalePage(register: register),
);

void main() {
  testWidgets(
    'salir de pedidos cancela la búsqueda pendiente y la recupera al volver',
    (tester) async {
      final register = _PagedRegister();
      addTearDown(register.dispose);
      await tester.pumpWidget(_app(register));
      await tester.tap(find.text('Pedidos'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Buscar por número de ticket'),
        'OLD-LAST',
      );
      await tester.tap(find.text('Productos'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(register.calls, 1);
      await tester.tap(find.text('Pedidos'));
      await tester.pumpAndSettle();
      expect(register.queries.last, 'OLD-LAST');
      expect(find.text('POS/1'), findsOneWidget);
    },
  );
  testWidgets(
    'productos no carga tickets; pedidos pagina al bajar y busca fuera de la página',
    (tester) async {
      final register = _PagedRegister();
      addTearDown(register.dispose);
      await tester.pumpWidget(_app(register));
      await tester.pumpAndSettle();
      expect(register.calls, 0);
      await tester.tap(find.text('Pedidos'));
      await tester.pumpAndSettle();
      expect(register.calls, 1);
      expect(find.text('POS/120'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('POS/70'),
        450,
        maxScrolls: 60,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(register.calls, 2);
      expect(find.text('POS/70'), findsOneWidget);
      final search = find.widgetWithText(
        TextFormField,
        'Buscar por número de ticket',
      );
      await tester.enterText(search, 'OLD-LAST');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(register.queries.last, 'OLD-LAST');
      expect(find.text('POS/1'), findsOneWidget);
      expect(find.text('LOCAL-120'), findsNothing);
    },
  );

  testWidgets(
    'un error de lectura muestra reintento sin bloquear los productos',
    (tester) async {
      final register = _PagedRegister()..fail = true;
      addTearDown(register.dispose);
      await tester.pumpWidget(_app(register));
      await tester.tap(find.text('Pedidos'));
      await tester.pumpAndSettle();
      expect(find.text('No se pudieron cargar los tickets.'), findsOneWidget);
      register.fail = false;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('POS/120'), findsOneWidget);
      await tester.tap(find.text('Productos'));
      await tester.pumpAndSettle();
      expect(
        find.text('Buscar por nombre, referencia o código'),
        findsOneWidget,
      );
    },
  );
}
