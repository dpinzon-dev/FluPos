import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/odoo_credentials.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';
import 'package:flu_pos/data/database_retry.dart';
import 'package:flu_pos/data/local_tickets.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/scanner_mode.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';

class Register extends ChangeNotifier {
  Register({this.onStartupStage});

  /// Optional diagnostics, without credentials, customer data, or sale contents.
  final void Function(String stage, Duration elapsed)? onStartupStage;

  Future<T> _startupStep<T>(String name, Future<T> Function() operation) async {
    if (kReleaseMode && onStartupStage == null) return operation();
    final task = TimelineTask()..start('FluPos startup: $name');
    final watch = Stopwatch()..start();
    try {
      return await operation();
    } finally {
      watch.stop();
      task.finish();
      onStartupStage?.call(name, watch.elapsed);
    }
  }

  static const _credentials = OdooCredentials();
  late final Database _db;
  CatalogImageLoader? catalogImages;
  int _catalogListener = 0;
  Catalog? catalog;
  PosRecord? profile;
  Odoo? _odoo;
  bool _requiresSignIn = false;
  bool get requiresSignIn => _requiresSignIn;
  Future<void>? _forgetInvalidKey;
  bool _savingCredentials = false;

  /// Unsent orders needing attention. Historical pages are loaded separately.
  List<PosRecord> history = [];
  LocalTickets? _tickets;
  final _refundHistory = <String, PosRecord>{};
  String? _historyScope;
  int ticketRevision = 0;
  List<ActiveOrder> activeOrders = [ActiveOrder(1)];
  int activeOrderId = 1;
  ActiveOrder get activeOrder =>
      activeOrders.firstWhere((o) => o.id == activeOrderId);
  Map<int, num> get cart => activeOrder.items;
  PosRecord? get customer {
    final id = activeOrder.customerId;
    if (id == null) return null;
    return catalog?.customers
        .where((row) => row['id'] == id && customerRestriction(row) == null)
        .firstOrNull;
  }

  bool busy = false;
  bool saving = false;
  String? checkoutStage;
  Future<void> _ordersWrite = Future<void>.value();
  bool _disposed = false;
  int? refundingOrderId;
  String? status;
  bool connected = false;
  ThemeMode themeMode = ThemeMode.system;
  String themeColor = 'wine';
  bool showCurrencySymbol = false;
  bool showCategoryImages = false;
  bool showCartImages = false;
  bool hideCopDecimals = false;
  bool backspace = false;
  bool leftHanded = false;
  bool weightByPrice = false;
  int weightGrams = 5;
  double scannerScale = .72;
  ScannerMode scannerMode = ScannerMode.tap;
  int scannerSeconds = defaultScannerSeconds;
  PosRecord printer = {};
  Future<void>? _syncInProgress;
  final _printingTickets = <String, Completer<PosRecord>>{};
  String language = 'es';
  Map<String, dynamic> _quickProducts = {};
  String get _scope => profile == null ? '' : registerScope(profile!);
  String get _quickProductKey => '$_scope:${catalog!.config}';
  List<QuickSaleLine> get quickItems => activeOrder.quickItems;
  List<PosRecord> get quickProducts => [
    for (final product in catalog!.products)
      if (product['unsupported'] != true && product['to_weight'] != true)
        product,
  ];
  PosRecord? get quickProduct => quickProducts
      .where((product) => product['id'] == _quickProducts[_quickProductKey])
      .firstOrNull;
  bool get canSetPrice => catalog?.data['can_set_price'] == true;
  bool get canSelectPricelist => catalog?.data['can_select_pricelist'] == true;
  bool get canDiscountLine => catalog?.data['can_discount_line'] == true;
  bool get canDiscountOrder => catalog?.data['can_discount_order'] == true;

  Catalog pricingCatalog(Catalog snapshot) {
    final automatic = relation(customer?['property_product_pricelist']);
    final available = snapshot.pricelists.map((list) => list['id']);
    return snapshot.withPricelist(
      activeOrder.manualPricelistId ??
          (available.contains(automatic) ? automatic : snapshot.pricelistId),
    );
  }

  Quote quote(Catalog snapshot, DateTime time) {
    final manual = activeOrder.manualPricelistId;
    if (manual != null &&
        !snapshot.pricelists.any((list) => list['id'] == manual)) {
      throw const FormatException(
        'La tarifa seleccionada ya no está disponible en esta caja.',
      );
    }
    return pricingCatalog(snapshot)
        .withScannedProducts(activeOrder.scannedProducts.values)
        .quote(
          cart,
          time,
          quickItems: quickItems,
          manualPrices: activeOrder.manualPrices,
          discounts: activeOrder.discounts,
          orderDiscount: activeOrder.orderDiscount,
        );
  }

  Catalog get saleCatalog =>
      catalog!.withScannedProducts(activeOrder.scannedProducts.values);

  PosRecord? get lastScannedProduct {
    final id = activeOrder.lastScannedProductId;
    if (id == null || !cart.containsKey(id)) return null;
    return saleCatalog.products.where((p) => p['id'] == id).firstOrNull;
  }

  Quote? get lastScannedQuote {
    final product = lastScannedProduct;
    if (product == null) return null;
    final id = product['id'] as int;
    try {
      return pricingCatalog(saleCatalog).quote(
        {id: cart[id]!},
        DateTime.now(),
        manualPrices: activeOrder.manualPrices,
        discounts: activeOrder.discounts,
      );
    } on FormatException {
      return null;
    }
  }

  Future<PosRecord?> lookupBarcode(String code) async {
    final current = catalog!;
    final local = saleCatalog.products
        .where((product) => product['barcode'] == code)
        .firstOrNull;
    if (local != null) return local;
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Conéctate a Odoo para buscar este código.');
    }
    return odoo.productByBarcode(current, code);
  }

  bool addScannedProduct(PosRecord product, {double? weight}) {
    if (saving || !canSell) return false;
    final id = product['id'] as int;
    final quantity = (cart[id] ?? 0) + (weight ?? 1);
    pricingCatalog(saleCatalog)
        .withScannedProducts([product])
        .quote(
          {id: quantity},
          DateTime.now(),
          manualPrices: activeOrder.manualPrices,
        );
    if (!catalog!.products.any((row) => row['id'] == id)) {
      activeOrder.scannedProducts[id] = product;
    }
    activeOrder.lastScannedProductId = id;
    if (product['to_weight'] == true) {
      setWeight(id, quantity.toDouble(), preserveMinimum: true);
    } else {
      cart[id] = quantity;
      _ordersChanged();
    }
    return true;
  }

  Iterable<PosRecord> get pendingUploads => history.where(isPendingUpload);
  int get pending => pendingUploads.length;
  bool get canDiscardUpload =>
      catalog != null &&
      !requiresSignIn &&
      !busy &&
      !saving &&
      refundingOrderId == null;
  bool get hasUnsentClosedSessionRefunds =>
      history.any((row) => row['blocked'] == 2 && !needsReconciliation(row));
  List<PosRecord> get reconciliationOrders =>
      history.where(needsReconciliation).toList();
  bool get sessionClosed => catalog?.data['session_closed'] == true;
  bool get canSell => !requiresSignIn && catalog?.data['can_sell'] != false;
  static const closedSaleWarning =
      'Estás vendiendo sin caja abierta. Guarda la venta y autoriza su envío al abrir una caja ese mismo día.';
  static const localOnlyWarning =
      'Hay ventas que quedaron solo en este dispositivo. Antes de cerrar la próxima caja, verifica que todas estén sincronizadas.';
  static const uploadDiscardedNotice =
      'Se descartó la sincronización. El ticket queda en este dispositivo.';

  Future<bool> canRefund() async =>
      await _odoo?.canCreateOrders(catalog!.company) ?? false;

  Future<void> open() async {
    _db = await _startupStep('database', openRegisterDatabase);
    catalogImages = CatalogImageLoader(_db);
    _tickets = LocalTickets(_db);
    final settings = (await _startupStep(
      'settings',
      () => retryDatabaseBusy(() => _db.query('settings')),
    )).singleOrNull;
    themeMode =
        ThemeMode.values
            .where((mode) => mode.name == settings?['theme'])
            .firstOrNull ??
        ThemeMode.system;
    showCurrencySymbol = settings?['symbol'] == 1;
    themeColor = settings?['theme_color'] as String? ?? 'wine';
    showCategoryImages = settings?['category_images'] == 1;
    showCartImages = settings?['cart_images'] == 1;
    hideCopDecimals = settings?['hide_cop_decimals'] == 1;
    backspace = settings?['backspace'] == 1;
    leftHanded = settings?['left_handed'] == 1;
    weightByPrice = settings?['weight_price'] == 1;
    weightGrams = settings?['weight_grams'] as int? ?? 5;
    scannerScale = (settings?['scanner_scale'] as num? ?? .72)
        .clamp(.35, .9)
        .toDouble();
    scannerMode = parseScannerMode(settings?['scanner_mode']);
    scannerSeconds = parseScannerSeconds(settings?['scanner_seconds']);
    printer = jsonDecode(settings?['printer'] as String? ?? '{}') as PosRecord;
    language = settings?['language'] as String? ?? 'es';
    _quickProducts =
        jsonDecode(settings?['quick_products'] as String? ?? '{}') as PosRecord;
    final saved = await _startupStep(
      'catalog_read',
      () => loadCachedRegister(_db),
    );
    if (saved != null) {
      profile = jsonDecode(saved['profile'] as String) as PosRecord;
    }
    // The UI still waits for both branches: an invalid login cannot reach POS.
    // Network/Keystore waits can overlap the independent local restoration.
    await Future.wait<void>([
      if (saved != null) _restoreAccess(),
      () async {
        if (saved != null) {
          catalog = await _startupStep('catalog_decode', () async {
            final json = saved['catalog'] as String;
            final data = json.length < 256 * 1024
                ? _decodeCatalog(json)
                : await compute(
                    _decodeCatalog,
                    json,
                    debugLabel: 'FluPos catalog',
                  );
            return Catalog(data);
          });
          catalog!.data['hide_cop_decimals'] = hideCopDecimals;
        }
        await Future.wait<void>([
          _startupStep('history', () => retryDatabaseBusy(_loadHistory)),
          _startupStep(
            'active_orders',
            () => retryDatabaseBusy(_loadActiveOrders),
          ),
        ]);
      }(),
    ]);
    unawaited(sync());
    _startCatalogListener();
  }

  static PosRecord _decodeCatalog(String json) => jsonDecode(json) as PosRecord;

  Future<void> _restoreAccess() async {
    String? key;
    var hasSavedLogin = false;
    try {
      key = await _startupStep('key', () => _credentials.readKey(profile!));
      if (key == null || key.isEmpty) {
        hasSavedLogin = await _startupStep(
          'saved_login',
          () => _credentials.hasLogin(profile!),
        );
      }
    } on PlatformException {
      // A missing or inaccessible key is handled on the sign-in screen.
    }
    if ((key != null && key.isNotEmpty) || hasSavedLogin) {
      _adoptOdoo(
        Odoo(profile!['url'] as String, profile!['db'] as String, key ?? ''),
      );
    } else {
      _requiresSignIn = true;
    }
    await _startupStep('authentication', checkAuthentication);
  }

  void _adoptOdoo(Odoo odoo) {
    _odoo = odoo;
    _requiresSignIn = false;
    odoo.onSignInRequired = () => _requireSignIn(odoo);
    final uid = profile?['uid'] as int?;
    odoo.onRenewCredentials = uid == null
        ? null
        : () => _credentials.renew(
            odoo,
            uid,
            isCurrent: () =>
                identical(_odoo, odoo) &&
                !requiresSignIn &&
                !_savingCredentials,
          );
  }

  void _requireSignIn(Odoo odoo) {
    if (!identical(odoo, _odoo) || requiresSignIn || _savingCredentials) return;
    _requiresSignIn = true;
    connected = false;
    _catalogListener++;
    _forgetInvalidKey = _deleteInvalidKey(profile!);
    notifyListeners();
  }

  Future<void> _deleteInvalidKey(PosRecord profile) async {
    try {
      await _credentials.clearKey(profile);
    } on Exception {
      // The current app stays locked and the next launch validates the key again.
    }
  }

  Future<void> checkAuthentication() async {
    final odoo = _odoo;
    if (odoo == null || requiresSignIn) return;
    try {
      final uid = await odoo.identity().timeout(const Duration(seconds: 2));
      if (uid != profile?['uid']) _requireSignIn(odoo);
    } on OdooSignInRequired {
      _requireSignIn(odoo);
    } on Exception {
      // A server or network failure is not evidence of an invalid login.
    }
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

  Future<List<PosRecord>> recentOrders({String? ticket}) async {
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para consultar pedidos en Odoo.');
    }
    final result = await odoo.recentOrders(catalog!, ticket: ticket);
    await _loadRefundHistory(
      result.map((r) => r['id']).whereType<int>().toSet(),
    );
    return result;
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
    final result =
        matches.singleOrNull ??
        (throw const OdooError(
          'El ticket todavía no está confirmado en Odoo.',
        ));
    if (result['id'] case final int id) await _loadRefundHistory({id});
    return result;
  }

  Future<PosRecord> ticketForPrint(PosRecord order) async {
    if (order['id'] is int || order['pos_reference'] is String) return order;
    final uuid = order['uuid'] as String;
    final updated = await _db.query(
      'outbox',
      where: 'uuid = ?',
      whereArgs: [uuid],
    );
    if (updated.isEmpty ||
        [
          2,
          reconciliationPending,
          reconciliationDiscarded,
        ].contains(updated.single['blocked'])) {
      return order;
    }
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

  Iterable<PosRecord> _refunds(int id) => [
    ...history,
    ..._refundHistory.values.where(
      (r) => !history.any((h) => h['uuid'] == r['uuid']),
    ),
  ].where((row) => (row['order'] as PosRecord)['flu_refund_of'] == id);

  Future<void> _loadRefundHistory(Set<int> ids) async {
    if (_tickets == null || ids.isEmpty || catalog == null) return;
    final scope = _scope;
    final config = catalog!.config;
    final rows = await _tickets!.refunds(scope, config, ids);
    if (_scope != scope || catalog?.config != config) return;
    _refundHistory.removeWhere(
      (_, r) => ids.contains((r['order'] as PosRecord)['flu_refund_of']),
    );
    for (final row in rows) {
      _refundHistory[row['uuid'] as String] = row;
    }
  }

  Future<TicketPage> ticketPage({
    String query = '',
    bool reconcile = false,
    TicketCursor? before,
  }) async {
    final store = _tickets;
    if (store == null || catalog == null) {
      return TicketPage(
        history
            .where(
              (r) =>
                  (!reconcile || needsReconciliation(r)) &&
                  matchesTicket(r, query.trim().toLowerCase()),
            )
            .toList(),
        null,
        false,
      );
    }
    final scope = _scope;
    final config = catalog!.config;
    final result = await store.page(
      scope,
      config,
      query: query,
      reconcile: reconcile,
      before: before,
    );
    if (_scope != scope || catalog?.config != config) {
      return const TicketPage([], null, false);
    }
    return result;
  }

  bool hasPendingRefund(int id) => _refunds(id).any(isPendingUpload);

  String? refundStatus(int id) {
    if (refundingOrderId == id) return 'Procesando reembolso…';
    final refunds = _refunds(id);
    final row =
        refunds.where(isPendingUpload).firstOrNull ?? refunds.firstOrNull;
    if (row == null) return null;
    if (row['remote'] != null) return 'Reembolso confirmado';
    return switch (row['blocked']) {
      2 || reconciliationDiscarded => 'Reembolso sin sincronizar · Solo local',
      1 => 'Reembolso por revisar',
      _ => 'Reembolso pendiente',
    };
  }

  Future<PosRecord> refundOptions(int id) async {
    final odoo = _odoo;
    if (odoo == null) {
      throw const OdooError('Inicia sesión para devolver un pedido.');
    }
    if (sessionClosed) throw const SessionClosed();
    final current = catalog!;
    return odoo.prepareCashRefund(
      company: current.company,
      config: current.config,
      cashMethods: current.methods
          .where((m) => m['type'] == 'cash')
          .map((m) => m['id'] as int),
      id: id,
    );
  }

  Future<PosRecord> refundCash(int id, Map<int, double> quantities) async {
    if (busy || saving || refundingOrderId != null || hasPendingRefund(id)) {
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
        final original = await refundOptions(id);
        const uuid = Uuid();
        final date = odooDate(DateTime.now());
        order = cashRefundOrder(
          current,
          original,
          id,
          date,
          uuid.v4,
          quantities,
        );
        order['receipt_customer'] = await odoo.receiptCustomer(
          current,
          original['partner_id'],
        );
        order['receipt_cashier'] = current.data['receipt_cashier'];
        await _db.transaction(
          (transaction) => _enqueue(transaction, current, order),
        );
        await _loadHistory();
      } finally {
        busy = false;
        saving = false;
        notifyListeners();
      }
      await sync(preferredUuid: order['uuid'] as String);
      final saved = await _tickets!.find(
        _scope,
        current.config,
        order['uuid'] as String,
      );
      if (saved == null || saved['remote'] == null) {
        throw const OdooError(
          'Devolución pendiente de confirmar en Odoo. Consulta Pedidos antes de entregar el efectivo.',
        );
      }
      _refundHistory[order['uuid'] as String] = saved;
      return saved['order'] as PosRecord;
    } finally {
      refundingOrderId = null;
      notifyListeners();
    }
  }

  Future<void> saveSettings({
    ThemeMode? theme,
    String? color,
    bool? symbol,
    bool? categoryImages,
    bool? cartImages,
    bool? hideDecimals,
    bool? eraseDigit,
    bool? left,
    bool? weightPrice,
    int? weightPrecision,
    double? scanScale,
    ScannerMode? scanMode,
    int? scanSeconds,
    PosRecord? printSettings,
    String? locale,
    PosRecord? quickProduct,
  }) async {
    themeMode = theme ?? themeMode;
    themeColor = color ?? themeColor;
    showCurrencySymbol = symbol ?? showCurrencySymbol;
    showCategoryImages = categoryImages ?? showCategoryImages;
    showCartImages = cartImages ?? showCartImages;
    hideCopDecimals = hideDecimals ?? hideCopDecimals;
    catalog?.data['hide_cop_decimals'] = hideCopDecimals;
    backspace = eraseDigit ?? backspace;
    leftHanded = left ?? leftHanded;
    weightByPrice = weightPrice ?? weightByPrice;
    weightGrams = weightPrecision ?? weightGrams;
    scannerScale = scanScale ?? scannerScale;
    scannerMode = scanMode ?? scannerMode;
    scannerSeconds = parseScannerSeconds(scanSeconds ?? scannerSeconds);
    printer = printSettings ?? printer;
    language = locale ?? language;
    if (quickProduct != null) {
      final key = _quickProductKey;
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
      'theme_color': themeColor,
      'symbol': showCurrencySymbol ? 1 : 0,
      'category_images': showCategoryImages ? 1 : 0,
      'cart_images': showCartImages ? 1 : 0,
      'hide_cop_decimals': hideCopDecimals ? 1 : 0,
      'backspace': backspace ? 1 : 0,
      'left_handed': leftHanded ? 1 : 0,
      'weight_price': weightByPrice ? 1 : 0,
      'weight_grams': weightGrams,
      'scanner_scale': scannerScale,
      'scanner_mode': scannerMode.name,
      'scanner_seconds': scannerSeconds,
      'printer': jsonEncode(printer),
      'language': language,
      'quick_products': jsonEncode(_quickProducts),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> configure(
    Odoo odoo,
    int config, {
    String? username,
    String? password,
  }) async {
    if (busy || saving) {
      throw const OdooError('Espera a que termine la operación.');
    }
    final switching = catalog != null && catalog!.config != config;
    final reconnecting = requiresSignIn;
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
        if (username ?? current?['login'] case final String login)
          'login': login,
      };
      _savingCredentials = true;
      await _forgetInvalidKey;
      await _credentials.save(
        next,
        odoo.key,
        username: username,
        password: password,
      );
      await _cache(next, fresh);
      if (switching || current == null) await _loadActiveOrders();
      await _loadHistory();
      final previous = _odoo;
      _adoptOdoo(odoo);
      _forgetInvalidKey = null;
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
      _savingCredentials = false;
      busy = false;
      notifyListeners();
    }
    _startCatalogListener();
    if (reconnecting) unawaited(sync());
  }

  Future<void> _cache(PosRecord next, Catalog fresh) async {
    fresh.data['hide_cop_decimals'] = hideCopDecimals;
    final prepared = await prepareCatalogImages(jsonEncode(fresh.data));
    final light = await _db.transaction(
      (db) => writeCachedRegister(db, jsonEncode(next), '', prepared: prepared),
    );
    if (profile == null || registerScope(profile!) != registerScope(next)) {
      catalogImages?.clear();
    }
    profile = next;
    catalog = Catalog(light);
  }

  Future<void> signOut() async {
    if (saving || refundingOrderId != null) {
      throw const OdooError('Espera a que termine la operación.');
    }
    if (_syncInProgress case final running?) await running;
    if (busy || saving || refundingOrderId != null) {
      throw const OdooError('Espera a que termine la operación.');
    }
    busy = true;
    try {
      await _db.transaction((db) async {
        await db.delete(
          'catalog_chunks',
          where: 'register_id = ?',
          whereArgs: [1],
        );
        await db.delete('register', where: 'id = ?', whereArgs: [1]);
        await db.delete('catalog_image_chunks');
        await db.delete('catalog_image_meta');
      });
      try {
        await _forgetInvalidKey;
        if (profile case final current?) await _credentials.clear(current);
      } finally {
        final previous = _odoo;
        final managed = profile?['managed_key'] == true;
        _catalogListener++;
        _odoo = null;
        _requiresSignIn = false;
        profile = null;
        catalog = null;
        catalogImages?.clear();
        connected = false;
        status = null;
        history = [];
        _refundHistory.clear();
        _historyScope = null;
        ticketRevision++;
        activeOrders = [ActiveOrder(1)];
        activeOrderId = 1;
        if (managed) {
          if (previous != null) unawaited(previous.revokeAndClose());
        } else {
          previous?.close();
        }
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _loadActiveOrders() async {
    activeOrders = [ActiveOrder(1)];
    activeOrderId = 1;
    final config = catalog?.config;
    if (config == null) return;
    final row = (await _db.query(
      'active_orders',
      where: 'scope = ? AND config = ?',
      whereArgs: [_scope, config],
    )).singleOrNull;
    if (row == null) return;
    final payload = jsonDecode(row['payload'] as String) as PosRecord;
    activeOrders = rows(payload['orders']).map(ActiveOrder.fromJson).toList();
    activeOrderId = payload['active'] as int;
  }

  PosRecord _activeOrdersValues(
    int config,
    List<ActiveOrder> orders,
    int active,
  ) => {
    'scope': _scope,
    'config': config,
    'payload': jsonEncode({
      'orders': orders.map((order) => order.toJson()).toList(),
      'active': active,
    }),
  };

  Future<void> _saveActiveOrders(
    DatabaseExecutor db,
    int config,
    List<ActiveOrder> orders,
    int active,
  ) async {
    await db.insert(
      'active_orders',
      _activeOrdersValues(config, orders, active),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _persistActiveOrders() {
    // Freeze both scope and contents now; a queued write must not use a later
    // cart, account or register. Keep edits ordered even while SQLite is busy.
    final values = _activeOrdersValues(
      catalog!.config,
      activeOrders,
      activeOrderId,
    );
    final write = _ordersWrite.then((_) async {
      await retryDatabaseBusy(
        () => _db.insert(
          'active_orders',
          values,
          conflictAlgorithm: ConflictAlgorithm.replace,
        ),
      );
    });
    // A failed edit must not poison future saves. Its caller still sees the
    // error, and the next full snapshot can recover all current edits.
    _ordersWrite = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  void _ordersChanged() {
    activeOrder.captureLineOrder();
    unawaited(
      _persistActiveOrders().catchError((Object error) {
        if (_disposed) return;
        status =
            'No se pudo guardar el carrito en el dispositivo. Mantén la app abierta e intenta cobrar de nuevo.';
        notifyListeners();
      }),
    );
    notifyListeners();
  }

  void switchOrder(int id) {
    if (saving ||
        requiresSignIn ||
        !activeOrders.any((order) => order.id == id)) {
      return;
    }
    activeOrderId = id;
    _ordersChanged();
  }

  void newOrder() {
    if (saving || requiresSignIn) return;
    final id = activeOrders.last.id + 1;
    activeOrders.add(ActiveOrder(id));
    switchOrder(id);
  }

  void discardOrder(int id) {
    if (saving || requiresSignIn) return;
    activeOrders.removeWhere((order) => order.id == id);
    if (activeOrders.isEmpty) activeOrders.add(ActiveOrder(id + 1));
    if (activeOrderId == id) activeOrderId = activeOrders.first.id;
    _ordersChanged();
  }

  void setWeight(int id, double weight, {bool preserveMinimum = false}) {
    if (saving || requiresSignIn || !weight.isFinite || weight <= 0) return;
    final product = saleCatalog.products
        .where((p) => p['id'] == id)
        .firstOrNull;
    final kilogram = product == null ? null : weightInSaleUnit(product, 1000);
    if (kilogram != null) {
      final original = preserveMinimum ? number(cart[id] ?? weight) : weight;
      if (!preserveMinimum || !activeOrder.minimumWeights.containsKey(id)) {
        activeOrder.minimumWeights[id] = original;
      }
    }
    cart[id] = weight;
    _ordersChanged();
  }

  double minimumWeight(int id) =>
      activeOrder.minimumWeights[id] ?? number(cart[id]);

  void changeWeight(int id, int direction) {
    if (saving || !canSell || (direction != -1 && direction != 1)) return;
    final product = saleCatalog.products
        .where((p) => p['id'] == id)
        .firstOrNull;
    if (product == null ||
        product['to_weight'] != true ||
        !cart.containsKey(id)) {
      return;
    }
    final kilogram = weightInSaleUnit(product, 1000);
    if (kilogram == null) return;
    final minimum = minimumWeight(id);
    final requested = number(cart[id]) + direction * kilogram;
    final next = double.parse(
      (requested < minimum ? minimum : requested).toStringAsFixed(6),
    );
    if (next == cart[id]) return;
    activeOrder.minimumWeights.putIfAbsent(id, () => minimum);
    cart[id] = next;
    _ordersChanged();
  }

  Future<void> _loadHistory() async {
    final config = catalog?.config;
    if (config == null) {
      history = [];
      return;
    }
    final scope = _scope;
    final rows = await _tickets!.attention(scope, config);
    if (_scope != scope || catalog?.config != config) return;
    final key = '$scope:$config';
    List<Object?> state(List<PosRecord> records) => [
      for (final r in records) ...[
        r['uuid'],
        r['remote'],
        r['blocked'],
        r['error'],
        r['payload'],
      ],
    ];
    if (_historyScope != key || !listEquals(state(history), state(rows))) {
      ticketRevision++;
    }
    if (_historyScope != key) _refundHistory.clear();
    _historyScope = key;
    history = rows;
  }

  Future<void> _enqueue(
    DatabaseExecutor db,
    Catalog current,
    PosRecord order, {
    int blocked = 0,
  }) async {
    final date = order['date_order'] as String;
    final sequence = await db.insert('outbox', {
      'scope': _scope,
      'config': current.config,
      'uuid': order['uuid'],
      'date': date,
      'payload': jsonEncode(order),
      'blocked': blocked,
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
    if (saving || requiresSignIn) return;
    final quantity = (cart[id] ?? 0) + delta;
    if (quantity < 1) return;
    cart[id] = quantity;
    _ordersChanged();
  }

  void removeProduct(int id) {
    if (saving || requiresSignIn) return;
    cart.remove(id);
    activeOrder.scannedProducts.remove(id);
    activeOrder.manualPrices.remove(id);
    activeOrder.discounts.remove(id);
    activeOrder.minimumWeights.remove(id);
    if (activeOrder.lastScannedProductId == id) {
      activeOrder.lastScannedProductId = null;
    }
    _ordersChanged();
  }

  String? customerRestriction(PosRecord row) {
    final data = catalog!.data;
    final prices = data['available_pricelists'];
    final positions = data['available_fiscal_positions'];
    final pricelist = relation(row['property_product_pricelist']);
    final fiscalPosition = relation(
      row['fiscal_position_id'] ?? row['property_account_position_id'],
    );
    // Older cached catalogs lack the POS lists, so only allow known defaults.
    if (prices == null || positions == null) {
      if (fiscalPosition != null ||
          (pricelist != null && pricelist != data['pricelist'])) {
        return 'Actualiza el catálogo para verificar este cliente.';
      }
      return null;
    }
    if (fiscalPosition != null && ids(positions).contains(fiscalPosition)) {
      return 'FluPos no puede aplicar la posición fiscal de este cliente.';
    }
    if (pricelist != null &&
        pricelist != data['pricelist'] &&
        ids(prices).contains(pricelist) &&
        !catalog!.pricelists.any((list) => list['id'] == pricelist)) {
      return 'FluPos no puede aplicar la tarifa de este cliente.';
    }
    return null;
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
    if (saving || requiresSignIn) return;
    final index = quickItems.indexOf(item);
    if (index == -1) return;
    activeOrder.removedQuickLine(index);
    quickItems.remove(item);
    _ordersChanged();
  }

  void quickQuantity(QuickSaleLine item, int delta) {
    if (saving || requiresSignIn || item.quantity + delta < 1) return;
    final index = quickItems.indexOf(item);
    if (index == -1) return;
    quickItems[index] = QuickSaleLine(
      item.productId,
      item.price,
      item.quantity + delta,
      discount: item.discount,
    );
    _ordersChanged();
  }

  Future<void> verifyPricePermission(
    Catalog snapshot, {
    bool allowOffline = false,
  }) async {
    final odoo = _odoo;
    bool? allowed;
    if (odoo != null) {
      try {
        allowed = await odoo
            .canChangePrices(snapshot.config, snapshot.company)
            .timeout(Duration(milliseconds: allowOffline ? 650 : 3000));
      } on SocketException {
        // A previously authorized order can still be queued offline.
      } on TimeoutException {
        // The server verifies the manual price again when the order syncs.
      }
    }
    if (allowed == null) {
      if (allowOffline && canSetPrice) return;
      throw const OdooError(
        'Conéctate a Odoo para verificar el permiso de cambiar precios.',
      );
    }
    final current = catalog;
    if (identical(odoo, _odoo) &&
        current?.config == snapshot.config &&
        current?.session == snapshot.session &&
        current!.data['can_set_price'] != allowed) {
      current.data['can_set_price'] = allowed;
      notifyListeners();
    }
    if (!allowed) {
      throw const OdooError(
        'Tu usuario de Odoo no tiene permiso para cambiar precios.',
      );
    }
  }

  Future<void> changeCartPrice(
    Catalog snapshot,
    ActiveOrder draft,
    int productId,
    double displayedPrice, {
    QuickSaleLine? quickItem,
  }) async {
    if (!displayedPrice.isFinite || displayedPrice < 0) return;
    await verifyPricePermission(snapshot);
    if (saving ||
        !canSell ||
        catalog?.config != snapshot.config ||
        catalog?.session != snapshot.session ||
        !identical(draft, activeOrder)) {
      return;
    }
    final product = saleCatalog.products
        .where((row) => row['id'] == productId)
        .firstOrNull;
    if (product == null || product['unsupported'] == true) return;
    final price = saleCatalog.priceWithoutAddedTax(product, displayedPrice);
    if (quickItem == null) {
      if (!cart.containsKey(productId)) return;
      draft.manualPrices[productId] = price;
    } else {
      final index = quickItems.indexOf(quickItem);
      if (index == -1 || quickItem.productId != productId) return;
      quickItems[index] = QuickSaleLine(
        productId,
        price,
        quickItem.quantity,
        discount: quickItem.discount,
      );
    }
    _ordersChanged();
  }

  void selectCustomer(PosRecord? row) {
    if (saving || requiresSignIn) return;
    activeOrder.customerId = row?['id'] as int?;
    _ordersChanged();
  }

  Future<PosRecord> _checkPricing(Catalog snapshot) async {
    final odoo = _odoo;
    if (odoo == null || requiresSignIn) {
      throw const OdooError(
        'Conéctate a Odoo para comprobar los permisos de precios.',
      );
    }
    try {
      return await odoo
          .pricingAccess(snapshot.config, snapshot.company)
          .timeout(const Duration(seconds: 3));
    } on SocketException {
      throw const OdooError(
        'Conéctate a Odoo para comprobar los permisos de precios.',
      );
    } on TimeoutException {
      throw const OdooError(
        'Conéctate a Odoo para comprobar los permisos de precios.',
      );
    }
  }

  bool _sameDraft(Catalog snapshot, ActiveOrder draft) =>
      !saving &&
      canSell &&
      identical(draft, activeOrder) &&
      catalog?.config == snapshot.config &&
      catalog?.session == snapshot.session;

  Future<void> selectPricelist(
    Catalog snapshot,
    ActiveOrder draft,
    int? id,
  ) async {
    if (id != null) {
      final access = await _checkPricing(snapshot);
      if (access['allowed'] != true ||
          !ids(access['pricelists']).contains(id) ||
          !snapshot.pricelists.any((list) => list['id'] == id)) {
        throw const OdooError(
          'Tu usuario de Odoo no tiene permiso para usar esta tarifa.',
        );
      }
    }
    if (!_sameDraft(snapshot, draft)) return;
    draft.manualPricelistId = id;
    _ordersChanged();
  }

  Future<void> changeDiscount(
    Catalog snapshot,
    ActiveOrder draft,
    double value, {
    int? productId,
    QuickSaleLine? quickItem,
  }) async {
    if (!validDiscount(value)) return;
    if (value > 0) {
      final access = await _checkPricing(snapshot);
      final allowed = productId == null
          ? access['allowed'] == true &&
                access['order_discount_product'] != null
          : access['line_discount'] == true;
      if (!allowed) {
        throw const OdooError(
          'Tu usuario de Odoo no tiene permiso para aplicar este descuento.',
        );
      }
    }
    if (!_sameDraft(snapshot, draft)) return;
    if (productId == null) {
      draft.orderDiscount = value;
    } else if (quickItem != null) {
      final index = quickItems.indexOf(quickItem);
      if (index == -1 || quickItem.productId != productId) return;
      quickItems[index] = QuickSaleLine(
        productId,
        quickItem.price,
        quickItem.quantity,
        discount: value,
      );
    } else {
      if (!cart.containsKey(productId)) return;
      if (value == 0) {
        draft.discounts.remove(productId);
      } else {
        draft.discounts[productId] = value;
      }
    }
    _ordersChanged();
  }

  Future<PosRecord?> checkout(
    Catalog snapshot,
    Quote quote,
    PosRecord method,
    int? partner, {
    double? tendered,
    List<PaymentPart>? payments,
    bool acceptClosedSession = false,
  }) async {
    if (saving || activeOrder.isEmpty) return null;
    if (requiresSignIn) throw const OdooSignInRequired();
    final soldAt = DateTime.now();
    saving = true;
    checkoutStage = 'Guardando carrito…';
    notifyListeners();
    late final PosRecord order;
    try {
      // Establish a durable fallback before any network check. The draft is
      // removed only in the same transaction that commits its paid ticket.
      try {
        await _persistActiveOrders();
      } catch (_) {
        throw const OdooError(
          'No se pudo guardar el carrito en el dispositivo. Mantén la app abierta e intenta cobrar de nuevo.',
        );
      }
      checkoutStage = 'Comprobando venta…';
      notifyListeners();
      if (catalog!.session != snapshot.session) {
        throw const SessionClosed();
      }
      if (!canSell) {
        throw const OdooError(
          'Tu usuario de Odoo no tiene permisos para registrar ventas.',
        );
      }
      final odoo = _odoo;
      if (odoo != null && !sessionClosed) {
        try {
          final state = await odoo
              .sessionState(snapshot.session, snapshot.config, snapshot.company)
              .timeout(const Duration(milliseconds: 650));
          if (state != 'opened') {
            await _setSessionClosed(snapshot, true);
          }
        } on SocketException {
          connected = false;
        } on TimeoutException {
          connected = false;
        }
      }
      if (quote.lines.any((line) => line['price_type'] == 'manual')) {
        await verifyPricePermission(snapshot, allowOffline: true);
      }
      if (requiresSignIn) throw const OdooSignInRequired();
      if (catalog!.session != snapshot.session ||
          catalog!.config != snapshot.config) {
        throw const SessionClosed();
      }
      final withoutSession = sessionClosed;
      if (withoutSession && !acceptClosedSession) throw const SessionClosed();
      final priced = pricingCatalog(snapshot);
      if (quote.pricelistId != priced.pricelistId) {
        throw const OdooError(
          'La tarifa cambió. Revisa el carrito antes de cobrar.',
        );
      }
      order = paidOrder(
        catalog: priced,
        quote: quote,
        method: method,
        time: soldAt,
        uuid: const Uuid().v4,
        customer: partner,
        tendered: tendered,
        payments: payments,
      );
      if (activeOrder.manualPricelistId != null) {
        order['receipt_manual_pricelist'] = true;
      } else if (priced.pricelistId != snapshot.pricelistId) {
        order['receipt_customer_pricelist'] = true;
      }
      if (activeOrder.orderDiscount > 0) {
        order['receipt_order_discount_product'] =
            (snapshot.data['order_discount_product'] as PosRecord?)?['id'];
      }
      final overrides =
          order['receipt_manual_pricelist'] == true ||
          order['receipt_order_discount_product'] != null ||
          quote.lines.any((line) => number(line['discount']) > 0);
      if (overrides) {
        if (odoo == null) {
          throw const OdooError(
            'Conéctate a Odoo para comprobar los permisos de precios.',
          );
        }
        try {
          await odoo
              .verifyOrderPricing(order, snapshot.config)
              .timeout(const Duration(seconds: 3));
        } on SocketException {
          throw const OdooError(
            'Conéctate a Odoo para comprobar los permisos de precios.',
          );
        } on TimeoutException {
          throw const OdooError(
            'Conéctate a Odoo para comprobar los permisos de precios.',
          );
        }
        if (requiresSignIn) throw const OdooSignInRequired();
      }
      order['receipt_method'] = payments != null && payments.length > 1
          ? 'Pago mixto'
          : method['name'];
      if (withoutSession) {
        order['session_id'] = 0;
        order['receipt_sold_without_session'] = true;
      }
      final blocked = withoutSession ? reconciliationPending : 0;
      if (partner != null) {
        order['receipt_customer'] = snapshot.customers
            .where((row) => row['id'] == partner)
            .firstOrNull;
      }
      order['receipt_cashier'] = snapshot.data['receipt_cashier'];
      if (activeOrder.scannedProducts.isNotEmpty) {
        order['receipt_product_units'] = {
          for (final entry in activeOrder.scannedProducts.entries)
            '${entry.key}': entry.value['uom_id'],
        };
      }
      final next = [
        for (final draft in activeOrders)
          if (draft.id != activeOrderId) draft,
      ];
      final replacement = ActiveOrder(activeOrders.last.id + 1);
      next.add(replacement);
      checkoutStage = 'Guardando venta…';
      notifyListeners();
      // Retry only after sqflite has rolled back the entire local transaction.
      // Keep the same UUID. Do not time out a write that could still commit.
      await retryDatabaseBusy(
        () => _db.transaction((transaction) async {
          await _enqueue(transaction, snapshot, order, blocked: blocked);
          await _saveActiveOrders(
            transaction,
            snapshot.config,
            next,
            replacement.id,
          );
        }),
      );
      activeOrders = next;
      activeOrderId = replacement.id;
      history = [
        {
          'uuid': order['uuid'],
          'date': order['date_order'],
          'config': snapshot.config,
          'blocked': blocked,
          'order': order,
        },
        ...history,
      ];
      ticketRevision++;
    } finally {
      saving = false;
      checkoutStage = null;
      notifyListeners();
    }
    if (soldWithoutSession(order)) {
      unawaited(sync());
      return order;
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
    PosRecord? catalogEvent,
  }) {
    if (_syncInProgress case final running?) return running;
    final job = _runSync(
      refresh: refresh,
      retry: retry,
      preferredUuid: preferredUuid,
      catalogEvent: catalogEvent,
    );
    return _syncInProgress = job.whenComplete(() => _syncInProgress = null);
  }

  Future<void> reconcileSale(String uuid) async {
    if (requiresSignIn) throw const OdooSignInRequired();
    if (busy || saving) {
      throw const OdooError('Espera a que termine la operación.');
    }
    final snapshot = catalog!;
    final row = reconciliationOrders
        .where((row) => row['uuid'] == uuid)
        .firstOrNull;
    if (row == null) return;
    final order = row['order'] as PosRecord;
    var queued = false;
    busy = true;
    notifyListeners();
    try {
      if (reconciliationExpired(order, DateTime.now())) {
        await _expireUpload(uuid);
        return;
      }
      if (order['company_id'] != snapshot.company) {
        throw const OdooError('La venta pertenece a otra compañía.');
      }
      final odoo = _odoo;
      if (odoo == null || sessionClosed || snapshot.session == 0) {
        throw const OdooError(
          'Abre la caja actual en Odoo para conciliar ventas.',
        );
      }
      if (await odoo.sessionState(
            snapshot.session,
            snapshot.config,
            snapshot.company,
          ) !=
          'opened') {
        await _setSessionClosed(snapshot, true);
        throw const OdooError(
          'Abre la caja actual en Odoo para conciliar ventas.',
        );
      }
      if (order['session_id'] != 0) {
        // Recover a sale whose previous response was lost before changing its session.
        final remote = await odoo.send(
          order,
          snapshot.config,
          snapshot.precision,
          reviewOnly: true,
          knownSessionState: 'opened',
        );
        if (remote != null) {
          await _recordSyncedSale(order, remote);
          return;
        }
      }
      final now = DateTime.now();
      if (reconciliationExpired(order, now)) {
        await _expireUpload(uuid);
        return;
      }
      final methods = snapshot.methods.map((method) => method['id']).toSet();
      if ((order['payment_ids'] as List).any(
        (payment) => !methods.contains(payment[2]['payment_method_id']),
      )) {
        throw const OdooError(
          'La caja actual no admite el método de pago de esta venta.',
        );
      }
      final updated = reconcileOrder(order, snapshot.session, now);
      if (requiresSignIn) throw const OdooSignInRequired();
      await _db.update(
        'outbox',
        {'blocked': 0, 'error': null, 'payload': jsonEncode(updated)},
        where:
            'uuid = ? AND scope = ? AND remote IS NULL AND blocked IN (2, ?)',
        whereArgs: [uuid, _scope, reconciliationPending],
      );
      queued = true;
    } on SaleReconciliationExpired {
      await _expireUpload(uuid);
    } finally {
      try {
        await _loadHistory();
      } finally {
        busy = false;
        notifyListeners();
      }
    }
    if (queued) await sync(preferredUuid: uuid);
  }

  Future<bool> discardPendingUpload(String uuid) async {
    if (requiresSignIn) throw const OdooSignInRequired();
    if (!canDiscardUpload) {
      throw const OdooError('Espera a que termine la operación.');
    }
    final row = pendingUploads.where((row) => row['uuid'] == uuid).firstOrNull;
    if (row == null) return false;
    final config = catalog!.config;
    busy = true;
    notifyListeners();
    try {
      final changed = await _db.update(
        'outbox',
        {'blocked': reconciliationDiscarded, 'error': uploadDiscardedNotice},
        where:
            'uuid = ? AND scope = ? AND config = ? AND remote IS NULL AND blocked = ?',
        whereArgs: [uuid, _scope, config, row['blocked']],
      );
      if (changed != 0 && (row['order'] as PosRecord)['flu_refund_of'] is int) {
        _refundHistory[uuid] = {
          ...row,
          'blocked': reconciliationDiscarded,
          'error': uploadDiscardedNotice,
        };
      }
      return changed != 0;
    } finally {
      try {
        await _loadHistory();
        if (status == 'Hay ventas que requieren revisión' &&
            !pendingUploads.any((row) => row['blocked'] == 1)) {
          status = null;
        }
      } finally {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _expireUpload(String uuid) async {
    await _db.update(
      'outbox',
      {
        'blocked': reconciliationDiscarded,
        'error': 'La venta sin caja pertenece a otro día.',
      },
      where: 'uuid = ? AND scope = ? AND remote IS NULL',
      whereArgs: [uuid, _scope],
    );
  }

  Future<void> _recordSyncedSale(PosRecord order, PosRecord remote) async {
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
        'blocked': 0,
        'payload': jsonEncode(saved),
      },
      where: 'uuid = ? AND scope = ?',
      whereArgs: [order['uuid'], _scope],
    );
    final waiter = _printingTickets[order['uuid']];
    if (order['flu_refund_of'] is int) {
      _refundHistory[order['uuid'] as String] = {
        'uuid': order['uuid'],
        'remote': remote['name'],
        'blocked': 0,
        'order': saved,
      };
    }
    if (waiter != null && !waiter.isCompleted) waiter.complete(saved);
    connected = true;
    status = 'Ventas sincronizadas';
    ticketRevision++;
  }

  Future<void> _runSync({
    required bool refresh,
    required bool retry,
    String? preferredUuid,
    PosRecord? catalogEvent,
  }) async {
    final odoo = _odoo;
    final current = catalog;
    if (odoo == null || current == null || busy || requiresSignIn) {
      return;
    }
    busy = true;
    notifyListeners();
    try {
      for (final row in reconciliationOrders) {
        if (reconciliationExpired(row['order'] as PosRecord, DateTime.now())) {
          await _expireUpload(row['uuid'] as String);
        }
      }
      final checkSession =
          catalogEvent == null ||
          catalogEvent['session'] == true ||
          pending > 0;
      final state = checkSession
          ? await odoo.sessionState(
              current.session,
              current.config,
              current.company,
            )
          : (sessionClosed ? 'closed' : 'opened');
      if (requiresSignIn) return;
      connected = true;
      await _setSessionClosed(current, state != 'opened');
      if (retry) {
        await _db.update(
          'outbox',
          {'blocked': 0},
          where: 'remote IS NULL AND blocked = 1 AND scope = ? AND config = ?',
          whereArgs: [_scope, current.config],
        );
      }
      final queue = (await _db.query(
        'outbox',
        where:
            'remote IS NULL AND blocked IN (0, 1) AND scope = ? AND config = ?',
        whereArgs: [_scope, current.config],
        orderBy: 'date, rowid',
      )).toList();
      final preferred = queue.indexWhere((row) => row['uuid'] == preferredUuid);
      if (preferred > 0) queue.insert(0, queue.removeAt(preferred));
      var guardMissing = false;
      for (final row in queue) {
        if (requiresSignIn) return;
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
          await _recordSyncedSale(order, remote);
        } on SaleReconciliationExpired {
          await _expireUpload(row['uuid'] as String);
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
            order['flu_refund_of'] != null
                ? {'error': localOnlyWarning, 'blocked': 2}
                : {
                    'error':
                        'La caja original cerró. Concilia la venta para enviarla.',
                    'blocked': reconciliationPending,
                  },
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
      final activeSession = state == 'opened' || !checkSession
          ? current.session
          : await odoo.currentSession(current.config);
      Catalog? fresh;
      if (refresh ||
          !current.data.containsKey('available_fiscal_positions') ||
          !current.data.containsKey('receipt_customer_fields_version') ||
          !current.data.containsKey('pricelist_rules') ||
          !current.data.containsKey('category_images_version') ||
          current.data['product_image_color_version'] != 1 ||
          current.data['catalog_order_version'] != 2 ||
          catalogEvent?['full'] == true ||
          (activeSession != null &&
              activeSession != current.session &&
              await odoo.sessionState(
                    activeSession,
                    current.config,
                    current.company,
                  ) ==
                  'opened')) {
        fresh = await odoo.catalog(current.config);
        if (fresh.company != current.company ||
            fresh.currency != current.currency ||
            fresh.precision != current.precision) {
          throw const OdooError('La compañía o moneda de la caja cambió.');
        }
      } else if (catalogEvent != null) {
        final changed = ids(catalogEvent['products']);
        if (changed.isNotEmpty) {
          fresh = await odoo.refreshProducts(catalog!, changed);
        }
        final stock = ids(catalogEvent['stock'] ?? []);
        if (stock.isNotEmpty) {
          fresh = await odoo.refreshStock(fresh ?? catalog!, stock);
        }
      }
      final timeFormat =
          fresh == null &&
              checkSession &&
              catalog!.data['receipt_time_format'] == null
          ? await odoo.receiptTimeFormat()
          : null;
      if (fresh != null || catalogEvent != null || timeFormat != null) {
        final data = (fresh ?? catalog!).data;
        await _cache(
          profile!,
          Catalog({
            ...data,
            'receipt_time_format': ?timeFormat,
            if (catalog!.session == data['session'] && sessionClosed)
              'session_closed': true,
            if (catalogEvent != null) 'catalog_cursor': catalogEvent['cursor'],
            if (catalogEvent == null &&
                current.data.containsKey('catalog_cursor'))
              'catalog_cursor': current.data['catalog_cursor'],
          }),
        );
        if (fresh != null && !guardMissing) status = 'Catálogo actualizado';
      }
    } on SocketException {
      connected = false;
      status = 'Sin conexión con Odoo';
    } on TimeoutException {
      connected = false;
      status = 'Odoo no respondió a tiempo';
    } catch (error) {
      connected = error is OdooError && error.status == 403;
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

  void _startCatalogListener() {
    final listener = ++_catalogListener;
    final odoo = _odoo;
    if (odoo != null && !requiresSignIn) {
      unawaited(_listenToCatalog(odoo, listener));
    }
  }

  Future<void> _listenToCatalog(Odoo odoo, int listener) async {
    var delay = const Duration(seconds: 2);
    var checkOnReconnect = true;
    while (listener == _catalogListener) {
      try {
        final current = catalog!;
        final after = current.data['catalog_order_version'] == 2
            ? current.data['catalog_cursor'] as int?
            : null;
        final event = await odoo.catalogChanges(current.config, after);
        if (listener != _catalogListener) return;
        final changed = event['cursor'] != after || event['full'] == true;
        if (changed || pending > 0 || !connected || checkOnReconnect) {
          if (_syncInProgress case final running?) await running;
          while (listener == _catalogListener && (busy || saving)) {
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
          if (listener != _catalogListener) return;
          await sync(catalogEvent: changed ? event : null);
          if (changed && catalog?.data['catalog_cursor'] != event['cursor']) {
            await Future<void>.delayed(delay);
            delay = Duration(seconds: (delay.inSeconds * 2).clamp(2, 30));
            continue;
          }
          checkOnReconnect = !connected;
        }
        delay = const Duration(seconds: 2);
      } on OdooError catch (error) {
        if (listener != _catalogListener) return;
        checkOnReconnect = true;
        if (error.status == 401 || error.status == 403) {
          connected = error.status == 403;
          status = error.message;
          notifyListeners();
          return;
        }
        if (error.status == 404 ||
            error.message.contains('flupos_catalog_changes')) {
          // Older installations still support a periodic full refresh.
          await sync(refresh: true);
          await Future<void>.delayed(const Duration(minutes: 2));
          continue;
        }
        connected = false;
        status = error.message;
        notifyListeners();
        await Future<void>.delayed(delay);
        delay = Duration(seconds: (delay.inSeconds * 2).clamp(2, 30));
      } on Exception {
        if (listener != _catalogListener) return;
        checkOnReconnect = true;
        connected = false;
        status = 'Sin conexión con Odoo';
        notifyListeners();
        await Future<void>.delayed(delay);
        delay = Duration(seconds: (delay.inSeconds * 2).clamp(2, 30));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    catalogImages?.clear();
    _catalogListener++;
    _odoo?.onSignInRequired = null;
    _odoo?.close();
    _odoo = null;
    super.dispose();
  }
}
