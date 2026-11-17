import 'pos.dart';

const reconciliationPending = 3;
const reconciliationDiscarded = 4;

bool isPendingUpload(PosRecord row) =>
    row['remote'] == null &&
    (row['blocked'] == 0 || row['blocked'] == 1 || needsReconciliation(row));

bool soldWithoutSession(PosRecord order) =>
    order['receipt_sold_without_session'] == true;

bool needsReconciliation(PosRecord row) =>
    row['remote'] == null &&
    row['order'] is PosRecord &&
    (row['order'] as PosRecord)['flu_refund_of'] == null &&
    (row['blocked'] == reconciliationPending || row['blocked'] == 2);

bool reconciliationExpired(PosRecord order, DateTime now) {
  if (!soldWithoutSession(order)) return false;
  final date = DateTime.tryParse(
    "${order['receipt_original_date'] ?? order['date_order']}Z",
  )?.toLocal();
  final today = now.toLocal();
  return date == null ||
      date.year != today.year ||
      date.month != today.month ||
      date.day != today.day;
}

PosRecord reconcileOrder(PosRecord order, int session, DateTime now) {
  if (reconciliationExpired(order, now)) {
    throw const FormatException('La venta sin caja pertenece a otro día.');
  }
  final original = order['receipt_original_date'] ?? order['date_order'];
  final date = soldWithoutSession(order) ? original : odooDate(now);
  return {
    ...order,
    'receipt_original_date': original,
    'session_id': session,
    'date_order': date,
    'payment_ids': [
      for (final payment in order['payment_ids'] as List)
        [
          payment[0],
          payment[1],
          {...payment[2] as PosRecord, 'payment_date': date},
        ],
    ],
  };
}
