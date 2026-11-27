import 'dart:collection';
import 'dart:convert';
import 'package:flu_pos/domain/pos.dart';

/// Keep historical tickets encoded until their contents are actually needed.
/// The same mutable order is reused by receipts, searches, and refunds.
class SavedSaleOrder extends MapBase<String, dynamic> {
  SavedSaleOrder(this._json, {this.date, this.config, this.sequence});

  final String _json;
  final String? date;
  final int? config;
  final Object? sequence;
  late final PosRecord _value = _decode();

  PosRecord _decode() {
    final order = jsonDecode(_json) as PosRecord;
    order['receipt_local_code'] ??= localTicketCode(date!, config!, sequence!);
    return order;
  }

  @override
  dynamic operator [](Object? key) => _value[key];
  @override
  void operator []=(String key, dynamic value) => _value[key] = value;
  @override
  Iterable<String> get keys => _value.keys;
  @override
  void clear() => _value.clear();
  @override
  dynamic remove(Object? key) => _value.remove(key);
}
