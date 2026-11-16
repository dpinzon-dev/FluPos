import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sold = DateTime(2026, 11, 17, 9);
  final sameDay = DateTime(2026, 11, 17, 18);
  final nextDay = DateTime(2026, 11, 18, 8);
  final original = {
    'uuid': 'ticket',
    'session_id': 3,
    'date_order': odooDate(sold),
    'receipt_local_code': 'local',
    'payment_ids': [
      [
        0,
        0,
        {'uuid': 'payment', 'payment_date': odooDate(sold), 'amount': 1200},
      ],
    ],
  };
  final withoutSession = {
    ...original,
    'session_id': 0,
    'receipt_sold_without_session': true,
  };

  test('las ventas de una caja vieja usan la hora de la sincronización', () {
    final updated = reconcileOrder(original, 7, nextDay);
    expect(updated['session_id'], 7);
    expect(updated['date_order'], odooDate(nextDay));
    expect(updated['receipt_original_date'], odooDate(sold));
    expect(updated['uuid'], 'ticket');
    expect(updated['receipt_local_code'], 'local');
    final payment = (updated['payment_ids'] as List).single[2] as PosRecord;
    expect(payment['payment_date'], odooDate(nextDay));
    expect(payment['uuid'], 'payment');
    expect(payment['amount'], 1200);
    expect(original['date_order'], odooDate(sold));
  });

  test(
    'las ventas sin caja conservan la hora solo en el mismo día calendario',
    () {
      final updated = reconcileOrder(withoutSession, 7, sameDay);
      expect(updated['session_id'], 7);
      expect(updated['date_order'], odooDate(sold));
      expect(reconciliationExpired(updated, nextDay), isTrue);
      expect(
        () => reconcileOrder(withoutSession, 7, nextDay),
        throwsFormatException,
      );
    },
  );

  test(
    'incluye pendientes antiguos y excluye devoluciones, descartes y envíos',
    () {
      final row = {'blocked': 2, 'order': original, 'remote': null};
      expect(needsReconciliation(row), isTrue);
      expect(
        needsReconciliation({...row, 'blocked': reconciliationPending}),
        isTrue,
      );
      expect(
        needsReconciliation({...row, 'blocked': reconciliationDiscarded}),
        isFalse,
      );
      expect(needsReconciliation({...row, 'remote': 'POS/123'}), isFalse);
      expect(
        needsReconciliation({
          ...row,
          'order': {...original, 'flu_refund_of': 3},
        }),
        isFalse,
      );
    },
  );
}
