import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/data/local_tickets.dart';
import 'package:flu_pos/domain/pos.dart';
import 'support/native_sqlite.dart';

void main() {
  late NativeSqlite db;
  late LocalTickets tickets;
  const date = '2026-11-27 12:00:00';
  Future<void> insert(
    int id, {
    String? remote = 'synced',
    int blocked = 0,
    String scope = 'account',
    int config = 7,
    Map<String, Object?> extra = const {},
    bool legacy = false,
  }) async {
    await db.insert('outbox', {
      'uuid': 'ticket-$id',
      'date': date,
      'scope': scope,
      'config': config,
      'remote': remote == 'synced' ? 'POS/$id' : remote,
      'blocked': blocked,
      'payload': jsonEncode({
        'amount_paid': 1000,
        'lines': [],
        if (!legacy) 'receipt_local_code': 'LOCAL-$id',
        ...extra,
      }),
    });
  }

  setUp(() async {
    db = NativeSqlite();
    tickets = LocalTickets(db);
    await db.execute(
      'CREATE TABLE outbox (uuid TEXT PRIMARY KEY, date TEXT, scope TEXT, config INTEGER, remote TEXT, blocked INTEGER, error TEXT, payload TEXT)',
    );
    await db.execute(
      'CREATE INDEX outbox_scope_date ON outbox(scope, config, date)',
    );
    await db.execute(
      'CREATE INDEX outbox_scope_remote ON outbox(scope, config, remote)',
    );
  });
  tearDown(() => db.close());

  test(
    'pagina por fecha y secuencia sin duplicados aunque llegue una venta nueva',
    () async {
      for (var i = 1; i <= 137; i++) {
        await insert(i);
      }
      final first = await tickets.page('account', 7);
      expect(first.rows, hasLength(50));
      expect(first.rows.first['uuid'], 'ticket-137');
      await insert(138);
      final second = await tickets.page('account', 7, before: first.cursor);
      final third = await tickets.page('account', 7, before: second.cursor);
      expect(second.rows, hasLength(50));
      expect(third.rows, hasLength(37));
      expect(third.hasMore, isFalse);
      final all = [...first.rows, ...second.rows, ...third.rows];
      expect(all.map((r) => r['uuid']).toSet(), hasLength(137));
      expect(all.last['uuid'], 'ticket-1');
      expect(all.any((r) => r['uuid'] == 'ticket-138'), isFalse);
    },
  );

  test(
    'el inicio recupera solo pendientes y conciliaciones de la cuenta y caja',
    () async {
      for (var i = 1; i <= 160; i++) {
        await insert(i);
      }
      for (var state = 0; state <= 4; state++) {
        await insert(200 + state, remote: null, blocked: state);
      }
      await insert(300, scope: 'other', remote: null);
      await insert(301, config: 8, remote: null);
      final attention = await tickets.attention('account', 7);
      expect(attention.map((r) => r['blocked']).toSet(), {0, 1, 2, 3});
      expect(attention, hasLength(4));
      expect(
        (await db.rawQuery('SELECT COUNT(*) AS n FROM outbox')).single['n'],
        167,
      );
    },
  );

  test(
    'encuentra tickets fuera de la primera página por códigos local y Odoo',
    () async {
      await insert(
        1,
        remote: 'POS_100%',
        extra: {
          'receipt_local_code': 'OLD-NEVER-VISIBLE',
          'pos_reference': 'SERVER-UNIQUE',
        },
      );
      for (var i = 2; i <= 110; i++) {
        await insert(i);
      }
      expect(
        (await tickets.page(
          'account',
          7,
        )).rows.any((r) => r['uuid'] == 'ticket-1'),
        isFalse,
      );
      for (final code in ['old-never-visible', 'server-unique', 'pos_100%']) {
        final page = await tickets.page('account', 7, query: code);
        expect(page.rows.single['uuid'], 'ticket-1');
      }
      expect(
        (await tickets.page('other', 7, query: 'server-unique')).rows,
        isEmpty,
      );
      expect(
        (await tickets.page('account', 7, query: "' OR 1=1 --")).rows,
        isEmpty,
      );
    },
  );

  test('busca códigos antiguos calculados y referencias Unicode', () async {
    await insert(1, legacy: true);
    final code = localTicketCode(date, 7, 1);
    expect(
      (await tickets.page('account', 7, query: code)).rows.single['uuid'],
      'ticket-1',
    );
    await insert(2, extra: {'pos_reference': 'RéfÉ-Única'});
    expect(
      (await tickets.page(
        'account',
        7,
        query: 'réfé-única',
      )).rows.single['uuid'],
      'ticket-2',
    );
  });

  test('no confunde nombres de productos con números de ticket', () async {
    for (var i = 1; i <= 75; i++) {
      await insert(i, extra: {'product': 'PRODUCT-ONLY'});
    }
    final page = await tickets.page('account', 7, query: 'product-only');
    expect(page.rows, isEmpty);
    expect(page.hasMore, isFalse);
  });

  test(
    'conciliación pagina candidatos y excluye devoluciones y descartes',
    () async {
      await insert(1, remote: null, blocked: 3);
      await insert(2, remote: null, blocked: 2);
      await insert(3, remote: null, blocked: 4);
      for (var i = 4; i < 70; i++) {
        await insert(i, remote: null, blocked: 2, extra: {'flu_refund_of': 17});
      }
      final page = await tickets.page('account', 7, reconcile: true);
      expect(page.rows.map((r) => r['uuid']).toList(), [
        'ticket-2',
        'ticket-1',
      ]);
      expect(page.hasMore, isFalse);
    },
  );

  test(
    'consulta reembolsos y tickets por UUID sin depender de páginas cargadas',
    () async {
      await insert(1, extra: {'flu_refund_of': 17});
      await insert(2, remote: null, blocked: 4, extra: {'flu_refund_of': 17});
      await insert(3, extra: {'flu_refund_of': 18});
      await insert(4, scope: 'other', extra: {'flu_refund_of': 17});
      for (var i = 5; i <= 100; i++) {
        await insert(i);
      }
      final refunds = await tickets.refunds('account', 7, {17});
      expect(refunds.map((r) => r['uuid']).toSet(), {'ticket-1', 'ticket-2'});
      expect(
        (await tickets.find('account', 7, 'ticket-1'))!['remote'],
        'POS/1',
      );
      expect(await tickets.find('other', 7, 'ticket-1'), isNull);
    },
  );
}
