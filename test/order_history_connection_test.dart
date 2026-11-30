import 'dart:async';
import 'dart:io';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/orders/order_history_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _HistoryRegister extends Register {
  _HistoryRegister({this.failure}) {
    catalog = Catalog({'currency': 'COP', 'decimals': 0, 'precision': 1});
  }
  Object? failure;
  Future<List<PosRecord>>? next;
  final tickets = <String?>[];
  final localOrders = <PosRecord>[];
  final records = <PosRecord>[
    {
      'id': 42,
      'name': 'POS/42',
      'date_order': '2026-11-30 12:00:00',
      'amount_total': 0,
      'account_move': false,
      'has_refundable_lines': false,
    },
  ];

  Future<List<PosRecord>> _result() async {
    if (failure case final error?) throw error;
    return next ?? Future.value(records);
  }

  @override
  Future<List<PosRecord>> recentOrders({String? ticket}) {
    tickets.add(ticket);
    return _result();
  }

  @override
  Future<PosRecord> findRemoteOrder(PosRecord order) async {
    localOrders.add(order);
    return (await _result()).single;
  }

  @override
  Future<bool> canRefund() async => false;

  @override
  Future<PosRecord> remoteReceipt(PosRecord order) async =>
      throw const SocketException('Failed host lookup: internal-host');
}

void main() {
  Widget app(
    _HistoryRegister register, {
    String language = 'es',
    String? ticket,
    PosRecord? localOrder,
  }) => MaterialApp(
    locale: Locale(language),
    supportedLocales: const [Locale('es'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: OrderHistoryPage(
      register: register,
      ticket: ticket,
      localOrder: localOrder,
    ),
  );

  testWidgets(
    'los fallos de red muestran una advertencia sin detalles técnicos',
    (tester) async {
      for (final error in [
        const SocketException('Failed host lookup: internal-host'),
        TimeoutException('Future not completed'),
        const HttpException('Connection closed before full header'),
      ]) {
        final register = _HistoryRegister(failure: error);
        addTearDown(register.dispose);
        await tester.pumpWidget(app(register));
        await tester.pumpAndSettle();
        expect(find.text('No conectado al servidor de Odoo.'), findsOneWidget);
        expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
        expect(find.text('Reintentar'), findsOneWidget);
        expect(find.textContaining('SocketException'), findsNothing);
        expect(find.textContaining('TimeoutException'), findsNothing);
        expect(find.textContaining('HttpException'), findsNothing);
        expect(find.textContaining('internal-host'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'reintentar conserva la búsqueda y muestra carga antes de recuperar los pedidos',
    (tester) async {
      final register = _HistoryRegister(
        failure: const SocketException('offline'),
      );
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register, ticket: 'POS/42'));
      await tester.pumpAndSettle();
      final pending = Completer<List<PosRecord>>();
      register.failure = null;
      register.next = pending.future;
      await tester.tap(find.text('Reintentar'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Reintentar'), findsNothing);
      expect(find.text('No conectado al servidor de Odoo.'), findsNothing);
      expect(register.tickets, ['POS/42', 'POS/42']);
      pending.complete(register.records);
      await tester.pumpAndSettle();
      expect(find.text('POS/42'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
      expect(register.localOrders, isEmpty);
    },
  );

  testWidgets(
    'reintentar un ticket local vuelve a consultar ese mismo pedido',
    (tester) async {
      final register = _HistoryRegister(
        failure: const SocketException('offline'),
      );
      addTearDown(register.dispose);
      final local = <String, dynamic>{'uuid': 'local-42'};
      await tester.pumpWidget(app(register, localOrder: local));
      await tester.pumpAndSettle();
      register.failure = null;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(register.localOrders, [local, local]);
      expect(register.tickets, isEmpty);
      expect(find.text('POS/42'), findsOneWidget);
    },
  );

  testWidgets('los errores de permisos y sesión conservan su mensaje', (
    tester,
  ) async {
    for (final error in [
      const OdooError(
        'Tu usuario de Odoo no tiene permiso para esta operación.',
        403,
      ),
      const OdooSignInRequired(),
    ]) {
      final register = _HistoryRegister(failure: error);
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register));
      await tester.pumpAndSettle();
      expect(find.text(error.message), findsOneWidget);
      expect(find.text('No conectado al servidor de Odoo.'), findsNothing);
      expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('la advertencia y el botón de reintento se traducen al inglés', (
    tester,
  ) async {
    final register = _HistoryRegister(
      failure: const SocketException('offline'),
    );
    addTearDown(register.dispose);
    await tester.pumpWidget(app(register, language: 'en'));
    await tester.pumpAndSettle();
    expect(find.text('Not connected to the Odoo server.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets(
    'perder conexión al abrir el recibo muestra el mismo aviso claro',
    (tester) async {
      final register = _HistoryRegister();
      addTearDown(register.dispose);
      await tester.pumpWidget(app(register));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver e imprimir recibo'));
      await tester.pump();
      expect(find.text('No conectado al servidor de Odoo.'), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    },
  );
}
