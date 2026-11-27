import 'package:flutter/foundation.dart';
import 'package:flu_pos/data/local_tickets.dart';
import 'package:flu_pos/domain/pos.dart';

typedef FetchTickets =
    Future<TicketPage> Function({
      String query,
      bool reconcile,
      TicketCursor? before,
    });

class TicketHistory extends ChangeNotifier {
  TicketHistory(this.fetch);
  final FetchTickets fetch;
  List<PosRecord> rows = [];
  String query = '';
  bool reconcile = false;
  bool loading = false;
  bool hasMore = true;
  Object? error;
  TicketCursor? _cursor;
  int _generation = 0;

  Future<void> reset({String query = '', bool reconcile = false}) {
    _generation++;
    this.query = query;
    this.reconcile = reconcile;
    rows = [];
    _cursor = null;
    hasMore = true;
    loading = false;
    error = null;
    return loadMore();
  }

  Future<void> loadMore() async {
    if (loading || !hasMore) return;
    final generation = _generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await fetch(
        query: query,
        reconcile: reconcile,
        before: _cursor,
      );
      if (generation != _generation) return;
      final known = rows.map((r) => r['uuid']).toSet();
      rows = [...rows, ...page.rows.where((r) => known.add(r['uuid']))];
      _cursor = page.cursor;
      hasMore = page.hasMore;
    } catch (failure) {
      if (generation == _generation) error = failure;
    } finally {
      if (generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }
}
