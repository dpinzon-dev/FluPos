import 'dart:convert';
import 'package:flu_pos/data/saved_sale_order.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('contar estados no decodifica tickets históricos ni descartados', () {
    final order = SavedSaleOrder('not parsed until opened');
    expect(
      isPendingUpload({'remote': 'POS/1', 'blocked': 0, 'order': order}),
      isFalse,
    );
    expect(
      needsReconciliation({'remote': null, 'blocked': 4, 'order': order}),
      isFalse,
    );
    expect(
      isPendingUpload({'remote': null, 'blocked': 4, 'order': order}),
      isFalse,
    );
    expect(() => order['lines'], throwsFormatException);
  });
  test(
    'conserva el contenido y las modificaciones al consultar el mismo ticket',
    () {
      final payload = {
        'receipt_local_code': 'LOCAL-1',
        'amount_total': 1000,
        'lines': [
          [
            0,
            0,
            {
              'product_id': 10,
              'qty': .6,
              'discount': 5,
              'tax_ids': [
                [
                  6,
                  0,
                  [1],
                ],
              ],
            },
          ],
        ],
      };
      final order = SavedSaleOrder(jsonEncode(payload));
      expect(order, payload);
      final lines = order['lines'];
      order['pos_reference'] = 'POS/1';
      expect(identical(order['lines'], lines), isTrue);
      expect(jsonDecode(jsonEncode(order)), {
        ...payload,
        'pos_reference': 'POS/1',
      });
      expect(order.remove('pos_reference'), 'POS/1');
      expect(order.containsKey('pos_reference'), isFalse);
    },
  );
  test('recupera el código local de tickets antiguos sin cambiar su fecha', () {
    const date = '2026-11-27 12:30:00';
    final order = SavedSaleOrder(
      '{"date_order":"$date","amount_total":1000}',
      date: date,
      config: 7,
      sequence: 42,
    );
    expect(order['receipt_local_code'], localTicketCode(date, 7, 42));
    expect(order['date_order'], date);
    expect(order['amount_total'], 1000);
  });
}
