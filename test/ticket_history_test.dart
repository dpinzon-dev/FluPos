import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/ticket_history.dart';
import 'package:flu_pos/data/local_tickets.dart';

void main() {
  test(
    'ignora respuestas de búsquedas antiguas y solicitudes duplicadas',
    () async {
      final first = Completer<TicketPage>();
      final second = Completer<TicketPage>();
      var calls = 0;
      final history = TicketHistory(({query = '', reconcile = false, before}) {
        calls++;
        return query == 'new' ? second.future : first.future;
      });
      addTearDown(history.dispose);
      final old = history.reset();
      await history.loadMore();
      expect(calls, 1);
      final latest = history.reset(query: 'new');
      first.complete(
        const TicketPage(
          [
            {'uuid': 'old'},
          ],
          null,
          false,
        ),
      );
      await old;
      expect(history.rows, isEmpty);
      expect(history.loading, isTrue);
      second.complete(
        const TicketPage(
          [
            {'uuid': 'new'},
          ],
          null,
          false,
        ),
      );
      await latest;
      expect(history.rows.single['uuid'], 'new');
      expect(history.loading, isFalse);
    },
  );

  test('conserva páginas anteriores al fallar y permite reintentar', () async {
    var calls = 0;
    final history = TicketHistory(({
      query = '',
      reconcile = false,
      before,
    }) async {
      calls++;
      if (calls == 2) throw StateError('Temporary read error');
      return calls == 1
          ? const TicketPage(
              [
                {'uuid': 'one'},
              ],
              TicketCursor('2026-11-27', 1),
              true,
            )
          : const TicketPage(
              [
                {'uuid': 'one'},
                {'uuid': 'two'},
              ],
              null,
              false,
            );
    });
    addTearDown(history.dispose);
    await history.reset();
    await history.loadMore();
    expect(history.rows.single['uuid'], 'one');
    expect(history.error, isNotNull);
    await history.loadMore();
    expect(history.rows.map((r) => r['uuid']).toList(), ['one', 'two']);
    expect(history.error, isNull);
    expect(history.hasMore, isFalse);
  });

  test('cerrar la pantalla invalida respuestas pendientes', () async {
    final page = Completer<TicketPage>();
    final history = TicketHistory(
      ({query = '', reconcile = false, before}) => page.future,
    );
    var notifications = 0;
    history.addListener(() => notifications++);
    final loading = history.reset();
    expect(notifications, 1);
    history.dispose();
    page.complete(
      const TicketPage(
        [
          {'uuid': 'late'},
        ],
        null,
        false,
      ),
    );
    await loading;
    expect(notifications, 1);
    expect(history.rows, isEmpty);
  });
}
