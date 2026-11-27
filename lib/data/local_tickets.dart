import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/database_retry.dart';
import 'package:flu_pos/data/saved_sale_order.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';

class TicketCursor {
  const TicketCursor(this.date, this.sequence);
  final String date;
  final int sequence;
}

class TicketPage {
  const TicketPage(this.rows, this.cursor, this.hasMore);
  final List<PosRecord> rows;
  final TicketCursor? cursor;
  final bool hasMore;
}

PosRecord localTicket(Map<String, Object?> row) => {
  ...row,
  'order': SavedSaleOrder(
    row['payload'] as String,
    date: row['date'] as String?,
    config: row['config'] as int?,
    sequence: row['ticket_sequence'],
  ),
};

bool matchesTicket(PosRecord row, String query) {
  if (query.isEmpty) return true;
  final order = row['order'] as PosRecord;
  return [
    row['uuid'],
    row['remote'],
    order['receipt_local_code'],
    order['pos_reference'],
  ].whereType<String>().any((code) => code.toLowerCase().contains(query));
}

class LocalTickets {
  LocalTickets(this.db);
  final DatabaseExecutor db;
  static const pageSize = 50;
  static const _columns = ['rowid AS ticket_sequence', '*'];

  Future<List<PosRecord>> attention(
    String scope,
    int config,
  ) => retryDatabaseBusy(() async {
    final rows = await db.query(
      'outbox',
      columns: _columns,
      where:
          'scope = ? AND config = ? AND remote IS NULL AND blocked IN (0, 1, 2, 3)',
      whereArgs: [scope, config],
      orderBy: 'date DESC, rowid DESC',
    );
    return rows
        .where(
          (r) => r['remote'] == null && [0, 1, 2, 3].contains(r['blocked']),
        )
        .map(localTicket)
        .toList();
  });

  Future<PosRecord?> find(String scope, int config, String uuid) =>
      retryDatabaseBusy(() async {
        final rows = await db.query(
          'outbox',
          columns: _columns,
          where: 'scope = ? AND config = ? AND uuid = ?',
          whereArgs: [scope, config, uuid],
          limit: 1,
        );
        return rows.isEmpty ? null : localTicket(rows.single);
      });

  Future<TicketPage> page(
    String scope,
    int config, {
    String query = '',
    bool reconcile = false,
    TicketCursor? before,
  }) => retryDatabaseBusy(() async {
    final search = query.trim().toLowerCase();
    final found = <PosRecord>[];
    var cursor = before;
    while (true) {
      final where = ['scope = ?', 'config = ?'];
      final args = <Object?>[scope, config];
      if (reconcile) where.add('remote IS NULL AND blocked IN (2, 3)');
      if (cursor != null) {
        where.add('(date < ? OR (date = ? AND rowid < ?))');
        args.addAll([cursor.date, cursor.date, cursor.sequence]);
      }
      // Candidate filtering happens in SQLite; exact ticket matching stays in
      // Dart so a product name in the payload cannot produce a false match.
      if (search.isNotEmpty && search.codeUnits.every((c) => c < 128)) {
        final pattern =
            '%${search.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%';
        where.add(
          r'''(uuid LIKE ? ESCAPE '\' OR remote LIKE ? ESCAPE '\' OR payload LIKE ? ESCAPE '\' OR payload NOT LIKE '%"receipt_local_code"%' OR payload LIKE '%"receipt_local_code":null%')''',
        );
        args.addAll([pattern, pattern, pattern]);
      }
      final rows = await db.query(
        'outbox',
        columns: _columns,
        where: where.join(' AND '),
        whereArgs: args,
        orderBy: 'date DESC, rowid DESC',
        limit: pageSize,
      );
      for (final raw in rows) {
        cursor = TicketCursor(
          raw['date'] as String,
          raw['ticket_sequence'] as int,
        );
        final row = localTicket(raw);
        if ((!reconcile || needsReconciliation(row)) &&
            matchesTicket(row, search)) {
          found.add(row);
        }
        if (found.length == pageSize) return TicketPage(found, cursor, true);
      }
      if (rows.length < pageSize) return TicketPage(found, cursor, false);
    }
  });

  /// Only used when a refund is viewed, never during startup. No JSON1 extension
  /// is required on older Android versions; decode just candidate refund rows.
  Future<List<PosRecord>> refunds(
    String scope,
    int config,
    Set<int> ids,
  ) => retryDatabaseBusy(() async {
    final found = <PosRecord>[];
    TicketCursor? cursor;
    while (true) {
      final rows = await db.query(
        'outbox',
        columns: _columns,
        where:
            'scope = ? AND config = ? AND payload LIKE ?${cursor == null ? '' : ' AND (date < ? OR (date = ? AND rowid < ?))'}',
        whereArgs: [
          scope,
          config,
          '%"flu_refund_of"%',
          if (cursor != null) ...[cursor.date, cursor.date, cursor.sequence],
        ],
        orderBy: 'date DESC, rowid DESC',
        limit: pageSize,
      );
      for (final raw in rows) {
        cursor = TicketCursor(
          raw['date'] as String,
          raw['ticket_sequence'] as int,
        );
        final row = localTicket(raw);
        if (ids.contains((row['order'] as PosRecord)['flu_refund_of'])) {
          found.add(row);
        }
      }
      if (rows.length < pageSize) return found;
    }
  });
}
