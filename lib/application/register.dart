import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/domain/pos.dart';

class Register extends ChangeNotifier {
  static const _secrets = FlutterSecureStorage();
  late final Database _db;
  Timer? _timer;
  Catalog? catalog;
  PosRecord? profile;
  Odoo? _odoo;
  List<PosRecord> history = [];
  List<ActiveOrder> activeOrders = [ActiveOrder(1)];
  int activeOrderId = 1;
  ActiveOrder get activeOrder =>
      activeOrders.firstWhere((o) => o.id == activeOrderId);
  Map<int, num> get cart => activeOrder.items;
  PosRecord? get customer => catalog?.customers
      .where(
        (row) => row['id'] == activeOrder.customerId && supportsCustomer(row),
      )
      .firstOrNull;
  bool busy = false;
  bool saving = false;
  int? refundingOrderId;
  String? status;
  bool connected = false;
  ThemeMode themeMode = ThemeMode.system;
  bool showCurrencySymbol = false;
  bool backspace = false;
  bool leftHanded = false;
  bool weightByPrice = false;
  int weightGrams = 5;
  PosRecord printer = {};
  Future<void>? _syncInProgress;
  final _printingTickets = <String, Completer<PosRecord>>{};
  String language = 'es';
  Map<String, dynamic> _quickProducts = {};
  List<QuickSaleLine> get quickItems => activeOrder.quickItems;
  List<PosRecord> get quickProducts => [
    for (final product in catalog!.products)
      if (product['unsupported'] != true && product['to_weight'] != true)
        product,
  ];
  PosRecord? get quickProduct => quickProducts
      .where((product) => product['id'] == _quickProducts['${catalog!.config}'])
      .firstOrNull;
  bool get canSetPrice => catalog?.data['can_set_price'] == true;

  Quote quote(Catalog snapshot, DateTime time) =>
      snapshot.quote(cart, time, quickItems: quickItems);

  int get pending => history
      .where((row) => row['remote'] == null && row['blocked'] != 2)
      .length;
  int get localOnly => history.where((row) => row['blocked'] == 2).length;
  bool get sessionClosed => catalog?.data['session_closed'] == true;
  bool get canSell => !sessionClosed && catalog?.data['can_sell'] != false;
  static const localOnlyWarning =
      'Hay ventas que quedaron solo en este dispositivo. Antes de cerrar la próxima caja, verifica que todas estén sincronizadas.';

  Future<bool> canRefund() async =>
      await _odoo?.canCreateOrders(catalog!.company) ?? false;

  Future<void> open() async {
    _db = await openRegisterDatabase();
    final settings = (await _db.query('settings')).singleOrNull;
    themeMode =
        ThemeMode.values
            .where((mode) => mode.name == settings?['theme'])
            .firstOrNull ??
        ThemeMode.system;
    showCurrencySymbol = settings?['symbol'] == 1;
    backspace = settings?['backspace'] == 1;
    leftHanded = settings?['left_handed'] == 1;
    weightByPrice = settings?['weight_price'] == 1;
    weightGrams = settings?['weight_grams'] as int? ?? 5;
    printer = jsonDecode(settings?['printer'] as String? ?? '{}') as PosRecord;
    language = settings?['language'] as String? ?? 'es';
    _quickProducts =
        jsonDecode(settings?['quick_products'] as String? ?? '{}') as PosRecord;
    final saved = (await _db.query('register')).singleOrNull;
    if (saved != null) {
      profile = jsonDecode(saved['profile'] as String) as PosRecord;
      catalog = Catalog(jsonDecode(saved['catalog'] as String) as PosRecord);
      String? key;
      try {
        key = await _secrets.read(key: 'odoo_key');
      } on PlatformException {
        status = 'Vuelve a iniciar sesión para sincronizar';
      }
      if (key != null) {
        _odoo = Odoo(profile!['url'] as String, profile!['db'] as String, key);
      } else {
        status = 'Vuelve a iniciar sesión para sincronizar';
      }
    }
    await _loadHistory();
    await _loadActiveOrders();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(sync());
    });
    unawaited(sync(refresh: true));
  }

  Future<List<PosRecord>> authenticate(Odoo odoo) async {
    final uid = await odoo.identity();
    final current = profile;
    if (current != null &&
        (current['uid'] != uid ||
            current['url'] != odoo.url ||
            current['db'] != odoo.database)) {
      throw const OdooError(
        'Usa el servidor, la base y el usuario de la caja guardada.',
      );
    }
    return odoo.configurations();
  }

  String money(num value) => catalog!.money(value, symbol: showCurrencySymbol);

  Future<List<PosRecord>> recentOrders({String? ticket}) {
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para consultar pedidos en Odoo.');
    }
    return odoo.recentOrders(catalog!, ticket: ticket);
  }

  Future<PosRecord> findRemoteOrder(PosRecord order) async {
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para consultar pedidos en Odoo.');
    }
    final matches = await odoo.recentOrders(
      catalog!,
      uuid: order['uuid'] as String,
    );
    return matches.singleOrNull ??
        (throw const OdooError(
          'El ticket todavía no está confirmado en Odoo.',
        ));
  }

  Future<PosRecord> ticketForPrint(PosRecord order) async {
    if (order['id'] is int || order['pos_reference'] is String) return order;
    final uuid = order['uuid'] as String;
    final updated = await _db.query(
      'outbox',
      where: 'uuid = ?',
      whereArgs: [uuid],
    );
    if (updated.isEmpty || updated.single['blocked'] == 2) return order;
    if (updated.single['remote'] != null) {
      return {
        ...order,
        ...jsonDecode(updated.single['payload'] as String) as PosRecord,
      };
    }
    final waiter = _printingTickets.putIfAbsent(uuid, Completer<PosRecord>.new);
    unawaited(() async {
      await sync(preferredUuid: uuid);
      if (!waiter.isCompleted && _printingTickets[uuid] == waiter) {
        await sync(preferredUuid: uuid);
      }
    }());
    try {
      return await waiter.future.timeout(
        const Duration(milliseconds: 900),
        onTimeout: () => order,
      );
    } finally {
      if (_printingTickets[uuid] == waiter) _printingTickets.remove(uuid);
    }
  }

  Future<PosRecord> remoteReceipt(PosRecord order) async {
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para consultar pedidos en Odoo.');
    }
    return odoo.receipt(catalog!, order);
  }

  bool hasRefund(int id) =>
      history.any((row) => (row['order'] as PosRecord)['flu_refund_of'] == id);

  String? refundStatus(int id) {
    if (refundingOrderId == id) return 'Procesando reembolso…';
    final row = history
        .where((row) => (row['order'] as PosRecord)['flu_refund_of'] == id)
        .firstOrNull;
    if (row == null) return null;
    if (row['remote'] != null) return 'Reembolso confirmado';
    return switch (row['blocked']) {
      2 => 'Reembolso sin sincronizar · Solo local',
      1 => 'Reembolso por revisar',
      _ => 'Reembolso pendiente',
    };
  }

  Future<PosRecord> refundCash(int id) async {
    if (busy || saving || refundingOrderId != null || hasRefund(id)) {
      throw const OdooError('Ya hay una devolución o una operación en curso.');
    }
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para devolver un pedido.');
    }
    final current = catalog!;
    if (sessionClosed) throw const SessionClosed();
    refundingOrderId = id;
    try {
      saving = true;
      busy = true;
      notifyListeners();
      late final PosRecord order;
      try {
        final original = await odoo.prepareCashRefund(
          company: current.company,
          config: current.config,
          cashMethods: current.methods
              .where((m) => m['type'] == 'cash')
              .map((m) => m['id'] as int),
          id: id,
        );
        const uuid = Uuid();
        final date = odooDate(DateTime.now());
        order = cashRefundOrder(current, original, id, date, uuid.v4);
        await _db.transaction(
          (transaction) => _enqueue(transaction, current, order),
        );
        await _loadHistory();
      } finally {
        busy = false;
        saving = false;
        notifyListeners();
      }
      await sync();
      final saved = history.firstWhere((row) => row['uuid'] == order['uuid']);
      if (saved['remote'] == null) {
        throw const OdooError(
          'Devolución pendiente de confirmar en Odoo. Consulta Pedidos antes de entregar el efectivo.',
        );
      }
      return saved['order'] as PosRecord;
    } finally {
      refundingOrderId = null;
      notifyListeners();
    }
  }

  Future<void> saveSettings({
    ThemeMode? theme,
    bool? symbol,
    bool? eraseDigit,
    bool? left,
    bool? weightPrice,
    int? weightPrecision,
    PosRecord? printSettings,
    String? locale,
    PosRecord? quickProduct,
  }) async {
    themeMode = theme ?? themeMode;
    showCurrencySymbol = symbol ?? showCurrencySymbol;
    backspace = eraseDigit ?? backspace;
    leftHanded = left ?? leftHanded;
    weightByPrice = weightPrice ?? weightByPrice;
    weightGrams = weightPrecision ?? weightGrams;
    printer = printSettings ?? printer;
    language = locale ?? language;
    if (quickProduct != null) {
      final key = '${catalog!.config}';
      if (quickProduct.isEmpty) {
        _quickProducts.remove(key);
      } else {
        _quickProducts[key] = quickProduct['id'];
      }
    }
    notifyListeners();
    await _db.insert('settings', {
      'id': 1,
      'theme': themeMode.name,
      'symbol': showCurrencySymbol ? 1 : 0,
      'backspace': backspace ? 1 : 0,
      'left_handed': leftHanded ? 1 : 0,
      'weight_price': weightByPrice ? 1 : 0,
      'weight_grams': weightGrams,
      'printer': jsonEncode(printer),
      'language': language,
      'quick_products': jsonEncode(_quickProducts),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> configure(Odoo odoo, int config) async {
    if (busy) throw const OdooError('Espera a que termine la sincronización.');
    final switching = catalog != null && catalog!.config != config;
    if (switching && (pending > 0 || saving)) {
      throw const OdooError(
        'Sincroniza los pedidos pendientes antes de cambiar de caja.',
      );
    }
    busy = true;
    notifyListeners();
    try {
      final uid = await odoo.identity();
      final fresh = await odoo.catalog(config);
      final current = profile;
      if (current != null &&
          (current['uid'] != uid ||
              current['url'] != odoo.url ||
              current['db'] != odoo.database ||
              (!switching &&
                  (catalog!.company != fresh.company ||
                      catalog!.currency != fresh.currency ||
                      catalog!.precision != fresh.precision)))) {
        throw const OdooError(
          'La identidad, compañía o moneda de la caja cambió.',
        );
      }
      final next = {
        'uid': uid,
        'url': odoo.url,
        'db': odoo.database,
        'managed_key': true,
      };
      await _secrets.write(key: 'odoo_key', value: odoo.key);
      await _cache(next, fresh);
      if (switching || current == null) await _loadActiveOrders();
      await _loadHistory();
      final previous = _odoo;
      _odoo = odoo;
      if (previous != null &&
          current?['managed_key'] == true &&
          previous.key != odoo.key) {
        unawaited(previous.revokeAndClose());
      } else {
        previous?.close();
      }
      connected = true;
      status = 'Catálogo actualizado';
    } finally {
      busy = false;
      notifyListeners();
    }
    unawaited(sync());
  }

  Future<void> _cache(PosRecord next, Catalog fresh) async {
    await _db.insert('register', {
      'id': 1,
      'profile': jsonEncode(next),
      'catalog': jsonEncode(fresh.data),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    profile = next;
    catalog = fresh;
  }

  Future<void> _loadActiveOrders() async {
    activeOrders = [ActiveOrder(1)];
    activeOrderId = 1;
    final config = catalog?.config;
    if (config == null) return;
    final row = (await _db.query(
      'active_orders',
      where: 'config = ?',
      whereArgs: [config],
    )).singleOrNull;
    if (row == null) return;
    final payload = jsonDecode(row['payload'] as String) as PosRecord;
    activeOrders = rows(payload['orders']).map(ActiveOrder.fromJson).toList();
    activeOrderId = payload['active'] as int;
  }

  Future<void> _saveActiveOrders(
    DatabaseExecutor db,
    int config,
    List<ActiveOrder> orders,
    int active,
  ) async {
    await db.insert('active_orders', {
      'config': config,
      'payload': jsonEncode({
        'orders': orders.map((order) => order.toJson()).toList(),
        'active': active,
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  void _ordersChanged() {
    unawaited(
      _saveActiveOrders(
        _db,
        catalog!.config,
        activeOrders,
        activeOrderId,
      ).catchError((Object error) {
        status = 'No se pudo guardar la orden local: $error';
        notifyListeners();
      }),
    );
    notifyListeners();
  }

  void switchOrder(int id) {
    if (saving || !activeOrders.any((order) => order.id == id)) return;
    activeOrderId = id;
    _ordersChanged();
  }

  void newOrder() {
    if (saving) return;
    final id = activeOrders.last.id + 1;
    activeOrders.add(ActiveOrder(id));
    switchOrder(id);
  }

  void discardOrder(int id) {
    if (saving) return;
    activeOrders.removeWhere((order) => order.id == id);
    if (activeOrders.isEmpty) activeOrders.add(ActiveOrder(id + 1));
    if (activeOrderId == id) activeOrderId = activeOrders.first.id;
    _ordersChanged();
  }

  void setWeight(int id, double weight) {
    if (saving || !weight.isFinite || weight <= 0) return;
    cart[id] = weight;
    _ordersChanged();
  }

  Future<void> _loadHistory() async {
    history =
        (await _db.query(
          'outbox',
          columns: ['rowid AS ticket_sequence', '*'],
          where: 'config = ?',
          whereArgs: [catalog?.config],
          orderBy: 'date DESC, rowid DESC',
        )).map((row) {
          final order = jsonDecode(row['payload'] as String) as PosRecord;
          order['receipt_local_code'] ??= localTicketCode(
            row['date'] as String,
            row['config'] as int,
            row['ticket_sequence']!,
          );
          return {...row, 'order': order};
        }).toList();
  }

  Future<void> _enqueue(
    DatabaseExecutor db,
    Catalog current,
    PosRecord order,
  ) async {
    final date = order['date_order'] as String;
    final sequence = await db.insert('outbox', {
      'config': current.config,
      'uuid': order['uuid'],
      'date': date,
      'payload': jsonEncode(order),
    });
    order['receipt_local_code'] = localTicketCode(
      date,
      current.config,
      sequence,
    );
    await db.update(
      'outbox',
      {'payload': jsonEncode(order)},
      where: 'uuid = ?',
      whereArgs: [order['uuid']],
    );
  }

  void quantity(int id, int delta) {
    if (saving) return;
    final quantity = (cart[id] ?? 0) + delta;
    if (quantity < 1) return;
    cart[id] = quantity;
    _ordersChanged();
  }

  void removeProduct(int id) {
    if (saving) return;
    cart.remove(id);
    _ordersChanged();
  }

  bool supportsCustomer(PosRecord row) {
    final pricelist = relation(row['property_product_pricelist']);
    return row['property_account_position_id'] == false &&
        (pricelist == null || pricelist == catalog!.data['pricelist']);
  }

  void addQuickItem(QuickSaleLine item) {
    if (saving ||
        !canSell ||
        !canSetPrice ||
        quickProduct?['id'] != item.productId ||
        !item.price.isFinite ||
        item.price <= 0 ||
        item.quantity < 1) {
      return;
    }
    quickItems.add(item);
    _ordersChanged();
  }

  void removeQuickItem(QuickSaleLine item) {
    if (saving) return;
    quickItems.remove(item);
    _ordersChanged();
  }

  void selectCustomer(PosRecord? row) {
    if (saving) return;
    activeOrder.customerId = row?['id'] as int?;
    _ordersChanged();
  }

  Future<PosRecord?> checkout(
    Catalog snapshot,
    Quote quote,
    PosRecord method,
    int? partner, {
    double? tendered,
  }) async {
    if (saving || activeOrder.isEmpty) return null;
    final soldAt = DateTime.now();
    saving = true;
    notifyListeners();
    late final PosRecord order;
    try {
      if (sessionClosed || catalog!.session != snapshot.session) {
        throw const SessionClosed();
      }
      if (!canSell) {
        throw const OdooError(
          'Tu usuario de Odoo no tiene permisos para registrar ventas.',
        );
      }
      final odoo = _odoo;
      if (odoo != null) {
        try {
          final state = await odoo
              .sessionState(snapshot.session, snapshot.config, snapshot.company)
              .timeout(const Duration(milliseconds: 650));
          if (state != 'opened') {
            await _setSessionClosed(snapshot, true);
            throw const SessionClosed();
          }
        } on SocketException {
          connected = false;
        } on TimeoutException {
          connected = false;
        }
      }
      if (sessionClosed ||
          catalog!.session != snapshot.session ||
          catalog!.config != snapshot.config) {
        throw const SessionClosed();
      }
      order = paidOrder(
        catalog: snapshot,
        quote: quote,
        method: method,
        time: soldAt,
        uuid: const Uuid().v4,
        customer: partner,
        tendered: tendered,
      );
      order['receipt_method'] = method['name'];
      final next = [
        for (final draft in activeOrders)
          if (draft.id != activeOrderId) draft,
      ];
      final replacement = ActiveOrder(activeOrders.last.id + 1);
      next.add(replacement);
      await _db.transaction((transaction) async {
        await _enqueue(transaction, snapshot, order);
        await _saveActiveOrders(
          transaction,
          snapshot.config,
          next,
          replacement.id,
        );
      });
      activeOrders = next;
      activeOrderId = replacement.id;
      history = [
        {
          'uuid': order['uuid'],
          'date': order['date_order'],
          'config': snapshot.config,
          'blocked': 0,
          'order': order,
        },
        ...history,
      ];
    } finally {
      saving = false;
      notifyListeners();
    }
    final uuid = order['uuid'] as String;
    final alreadyRunning = _syncInProgress;
    if (alreadyRunning == null) {
      unawaited(sync(preferredUuid: uuid));
    } else {
      unawaited(
        alreadyRunning.then((_) {
          final row = history.where((row) => row['uuid'] == uuid).firstOrNull;
          if (row?['remote'] == null && row?['blocked'] == 0) {
            return sync(preferredUuid: uuid);
          }
        }),
      );
    }
    return order;
  }

  Future<void> _setSessionClosed(Catalog current, bool closed) async {
    if (catalog?.config != current.config ||
        catalog?.session != current.session ||
        sessionClosed == closed) {
      return;
    }
    final next = Catalog({...catalog!.data, 'session_closed': closed});
    catalog = next;
    await _cache(profile!, next);
    notifyListeners();
  }

  Future<void> sync({
    bool refresh = false,
    bool retry = false,
    String? preferredUuid,
  }) {
    if (_syncInProgress case final running?) return running;
    final job = _runSync(
      refresh: refresh,
      retry: retry,
      preferredUuid: preferredUuid,
    );
    return _syncInProgress = job.whenComplete(() => _syncInProgress = null);
  }

  Future<void> _runSync({
    required bool refresh,
    required bool retry,
    String? preferredUuid,
  }) async {
    final odoo = _odoo;
    final current = catalog;
    if (odoo == null || current == null || busy) {
      return;
    }
    busy = true;
    notifyListeners();
    try {
      final state = await odoo.sessionState(
        current.session,
        current.config,
        current.company,
      );
      connected = true;
      await _setSessionClosed(current, state != 'opened');
      if (retry) {
        await _db.update(
          'outbox',
          {'blocked': 0},
          where: 'remote IS NULL AND blocked = 1 AND config = ?',
          whereArgs: [current.config],
        );
      }
      final queue = (await _db.query(
        'outbox',
        where: 'remote IS NULL AND blocked IN (0, 1) AND config = ?',
        whereArgs: [current.config],
        orderBy: 'date, rowid',
      )).toList();
      final preferred = queue.indexWhere((row) => row['uuid'] == preferredUuid);
      if (preferred > 0) queue.insert(0, queue.removeAt(preferred));
      var guardMissing = false;
      for (final row in queue) {
        final order = jsonDecode(row['payload'] as String) as PosRecord;
        try {
          final remote = await odoo.send(
            order,
            current.config,
            current.precision,
            reviewOnly: row['blocked'] == 1,
            knownSessionState: order['session_id'] == current.session
                ? state
                : null,
          );
          if (remote == null) continue;
          final saved = {
            ...order,
            'pos_reference': remote['pos_reference'],
            'receipt_remote_name': remote['name'],
            'user_id': remote['user_id'],
          };
          await _db.update(
            'outbox',
            {
              'remote': remote['name'],
              'error': null,
              'payload': jsonEncode(saved),
            },
            where: 'uuid = ?',
            whereArgs: [row['uuid']],
          );
          final waiter = _printingTickets[order['uuid']];
          if (waiter != null && !waiter.isCompleted) waiter.complete(saved);
          connected = true;
          status = 'Ventas sincronizadas';
        } on SessionClosed {
          final original = order['session_id'] as int;
          final originalState = await odoo.sessionState(
            original,
            current.config,
            current.company,
          );
          if (original == current.session && originalState != 'opened') {
            await _setSessionClosed(current, true);
          }
          if (originalState != 'closed') continue;
          await _db.update(
            'outbox',
            {'error': localOnlyWarning, 'blocked': 2},
            where: 'uuid = ?',
            whereArgs: [row['uuid']],
          );
        } on SessionGuardRequired catch (error) {
          status = error.message;
          guardMissing = true;
          // Other queued sales may belong to sessions that have since closed.
        } on OdooError catch (error) {
          final statusCode = error.status;
          if (statusCode == 401 ||
              statusCode == 403 ||
              (statusCode != null &&
                  (statusCode >= 500 || statusCode == 429))) {
            rethrow;
          }
          await _db.update(
            'outbox',
            {'error': error.message, 'blocked': 1},
            where: 'uuid = ?',
            whereArgs: [row['uuid']],
          );
          connected = true;
          status = 'Hay ventas que requieren revisión';
        }
      }
      final activeSession = state == 'opened'
          ? current.session
          : await odoo.currentSession(current.config);
      if (refresh ||
          (activeSession != null &&
              activeSession != current.session &&
              await odoo.sessionState(
                    activeSession,
                    current.config,
                    current.company,
                  ) ==
                  'opened')) {
        final fresh = await odoo.catalog(current.config);
        if (fresh.company != current.company ||
            fresh.currency != current.currency ||
            fresh.precision != current.precision) {
          throw const OdooError('La compañía o moneda de la caja cambió.');
        }
        await _cache(profile!, fresh);
        connected = true;
        if (!guardMissing) status = 'Catálogo actualizado';
      }
    } on SocketException {
      connected = false;
      status = 'Sin conexión con Odoo';
    } on TimeoutException {
      connected = false;
      status = 'Odoo no respondió a tiempo';
    } catch (error) {
      connected = false;
      status = error.toString();
    } finally {
      try {
        await _loadHistory();
      } finally {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _odoo?.close();
    super.dispose();
  }
}
