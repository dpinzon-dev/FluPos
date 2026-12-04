import 'dart:convert';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  testWidgets(
    'el botón abre los envíos pendientes y descartar conserva el ticket',
    (tester) async {
      databaseFactory = databaseFactorySqflitePlugin;
      addTearDown(() => databaseFactory = null);
      final profile = {'url': 'https://odoo.test', 'db': 'caja', 'uid': 17};
      const date = '2026-11-17 14:00:00';
      final saved = {
        'uuid': 'sale-uuid',
        'receipt_local_code': 'C7-20261117-090000-1',
        'amount_paid': 5000,
        'lines': [
          [
            0,
            0,
            {'qty': 1, 'full_product_name': 'Queso'},
          ],
        ],
      };
      final record = <String, Object?>{
        'ticket_sequence': 1,
        'uuid': 'sale-uuid',
        'date': date,
        'blocked': 1,
        'config': 7,
        'scope': registerScope(profile),
        'remote': null,
        'error': 'Odoo devolvió un pedido que requiere revisión.',
        'payload': jsonEncode(saved),
      };
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const db = MethodChannel('com.tekartik.sqflite');
      messenger.setMockMethodCallHandler(db, (call) async {
        final args = call.arguments;
        switch (call.method) {
          case 'getDatabasesPath':
            return 'D:/flupos-pending-uploads-test';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final statement = args['sql'] as String;
            if (statement == 'PRAGMA user_version') {
              return [
                  {'user_version': 15},
              ];
            }
            if (statement.contains('FROM outbox')) return [record];
            return <PosRecord>[];
          case 'update':
            expect(args['sql'], contains('remote IS NULL AND blocked = ?'));
            expect(args['arguments'], [
              reconciliationDiscarded,
              Register.uploadDiscardedNotice,
              'sale-uuid',
              registerScope(profile),
              7,
              1,
            ]);
            record['blocked'] = reconciliationDiscarded;
            record['error'] = Register.uploadDiscardedNotice;
            return 1;
          case 'execute':
            return args['inTransaction'] == true ? {'transactionId': 1} : null;
          default:
            throw StateError('Unexpected database call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(db, null));

      final register = Register();
      addTearDown(register.dispose);
      await register.open();
      register
        ..profile = profile
        ..catalog = Catalog({
          'config': 7,
          'name': 'Caja',
          'categories': [],
          'currency': 'COP',
          'decimals': 0,
          'products': [],
        })
        ..status = 'Hay ventas que requieren revisión'
        ..history = [
          {...record, 'order': saved},
        ];
      register.busy = true;
      await expectLater(
        register.discardPendingUpload('sale-uuid'),
        throwsA(isA<OdooError>()),
      );
      register.busy = false;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: SalePage(register: register),
        ),
      );
      await tester.tap(find.byTooltip('Envíos pendientes'));
      await tester.pumpAndSettle();
      expect(find.text('Envíos pendientes'), findsOneWidget);
      expect(
        find.textContaining('Venta · Revisar · COP 5.000'),
        findsOneWidget,
      );
      await tester.tap(find.text(saved['receipt_local_code'] as String));
      await tester.pumpAndSettle();
      expect(find.text('1 × Queso'), findsOneWidget);
      await tester.tap(find.text('Descartar sincronización'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Descartar sincronización'),
      );
      await tester.pumpAndSettle();
      expect(find.text('No hay envíos pendientes.'), findsOneWidget);
      expect(register.pending, 0);
      expect(register.status, isNull);
      expect(register.history, isEmpty);
      final retained = (await register.ticketPage()).rows.single;
      expect(retained['blocked'], reconciliationDiscarded);
      expect(retained['order'], saved);
      expect(await register.discardPendingUpload('sale-uuid'), isFalse);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  test(
    'una devolución descartada deja de estar pendiente y queda como solo local',
    () {
      final register = Register()
        ..history = [
          {
            'remote': null,
            'blocked': reconciliationDiscarded,
            'order': {'flu_refund_of': 17},
          },
        ];
      addTearDown(register.dispose);
      expect(register.pendingUploads, isEmpty);
      expect(register.hasPendingRefund(17), isFalse);
      expect(
        register.refundStatus(17),
        'Reembolso sin sincronizar · Solo local',
      );
    },
  );
}
