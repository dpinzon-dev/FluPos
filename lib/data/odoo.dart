import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';

class OdooError implements Exception {
  const OdooError(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

class OdooSignInRequired extends OdooError {
  const OdooSignInRequired()
    : super('Vuelve a iniciar sesión en Odoo para continuar.', 401);
}

class SessionClosed extends OdooError {
  const SessionClosed()
    : super('La caja está cerrada. Abre una sesión en Odoo para vender.');
}

class SessionGuardRequired extends OdooError {
  const SessionGuardRequired()
    : super('Instala FluPos Session Guard en Odoo para sincronizar ventas.');
}

class SaleReconciliationExpired extends OdooError {
  const SaleReconciliationExpired()
    : super('La venta sin caja pertenece a otro día.');
}

class Odoo {
  static const receiptContactFields = [
    'name',
    'vat',
    'street',
    'street2',
    'city',
    'state_id',
    'zip',
    'country_id',
    'email',
    'phone',
  ];
  static const receiptCustomerFields = [
    ...receiptContactFields,
    'parent_name',
    'pos_contact_address',
  ];
  static const _customerIdType = 'l10n_latam_identification_type_id';
  Odoo(this.url, this.database, String key) : _key = key {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Introduce una URL válida de Odoo.');
    }
  }

  final String url;
  final String database;
  String _key;
  String get key => _key;
  Future<String?> Function()? onRenewCredentials;
  Future<bool>? _renewingCredentials;
  bool _closed = false;
  void Function()? onSignInRequired;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  final _productImageFields = <int, Future<List<String>>>{};

  Future<dynamic> call(
    String model,
    String method,
    PosRecord args, {
    Duration responseTimeout = const Duration(seconds: 12),
  }) => _call(model, method, args, responseTimeout, renew: true);

  Future<bool> _renewCredentials(String rejectedKey) async {
    if (_closed) return false;
    if (key != rejectedKey) return true;
    final running = _renewingCredentials;
    if (running != null) return running;
    final renew = onRenewCredentials;
    if (renew == null) return false;
    final pending = () async {
      final refreshed = await renew();
      if (_closed ||
          refreshed == null ||
          refreshed.isEmpty ||
          refreshed == rejectedKey) {
        return false;
      }
      _key = refreshed;
      return true;
    }();
    _renewingCredentials = pending;
    try {
      return await pending;
    } finally {
      if (identical(_renewingCredentials, pending)) _renewingCredentials = null;
    }
  }

  Future<dynamic> _call(
    String model,
    String method,
    PosRecord args,
    Duration responseTimeout, {
    required bool renew,
  }) async {
    final requestKey = key;
    final request = await _http.postUrl(
      Uri.parse('$url/json/2/$model/$method'),
    );
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set('Authorization', 'Bearer $requestKey');
    request.headers.set('X-Odoo-Database', database);
    final payload = utf8.encode(jsonEncode(args));
    request.contentLength = payload.length;
    request.add(payload);
    final response = await request.close().timeout(responseTimeout);
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 401) {
      if (renew && await _renewCredentials(requestKey)) {
        return _call(model, method, args, responseTimeout, renew: false);
      }
      onSignInRequired?.call();
      throw const OdooSignInRequired();
    }
    if (response.statusCode == 403) {
      throw const OdooError(
        'Tu usuario de Odoo no tiene permiso para esta operación.',
        403,
      );
    }
    if (response.statusCode != 200) {
      String? message;
      try {
        message = (jsonDecode(body) as PosRecord)['message'] as String?;
      } on FormatException {
        // A proxy can send an HTML error page.
      } on TypeError {
        // Some errors have no JSON object.
      }
      if (message?.contains('FLUPOS_SESSION_CLOSED') == true) {
        throw const SessionClosed();
      }
      if (method == 'sync_flupos_order' &&
          (response.statusCode == 404 ||
              message?.contains('sync_flupos_order') == true)) {
        throw const SessionGuardRequired();
      }
      throw OdooError(
        message ?? 'Odoo respondió HTTP ${response.statusCode}.',
        response.statusCode,
      );
    }
    return jsonDecode(body);
  }

  Future<bool> canCreateOrders(int company) async {
    final context = {
      'allowed_company_ids': [company],
    };
    final allowed = await Future.wait([
      for (final model in ['pos.order', 'pos.order.line', 'pos.payment'])
        call(model, 'has_access', {'operation': 'create', 'context': context}),
    ]);
    return allowed.every((value) => value == true);
  }

  Future<bool> canChangePrices(
    int config,
    int company, {
    bool? restricted,
  }) async {
    final context = {
      'allowed_company_ids': [company],
    };
    restricted ??=
        (await read('pos.config', config, [
          'restrict_price_control',
        ], context))['restrict_price_control'] !=
        false;
    return !restricted ||
        await call('res.users', 'has_group', {
              'ids': [await identity()],
              'group_ext_id': 'point_of_sale.group_pos_manager',
              'context': context,
            }) ==
            true;
  }

  static const _pricingFields = [
    'pricelist_id',
    'use_pricelist',
    'available_pricelist_ids',
    'manual_discount',
    'module_pos_discount',
    'module_pos_hr',
  ];

  Future<PosRecord> pricingAccess(
    int config,
    int company, {
    PosRecord? settings,
  }) async {
    final context = {
      'allowed_company_ids': [company],
    };
    settings ??= await read('pos.config', config, _pricingFields, context);
    final uid = await identity();
    Future<bool> hasGroup(String group) async =>
        await call('res.users', 'has_group', {
          'ids': [uid],
          'group_ext_id': 'point_of_sale.$group',
          'context': context,
        }) ==
        true;
    var allowed = await hasGroup('group_pos_manager');
    if (!allowed && await hasGroup('group_pos_user')) {
      if (settings['module_pos_hr'] != true) {
        allowed = true;
      } else {
        try {
          final [user, roles] = await Future.wait([
            read('res.users', uid, ['employee_id'], context),
            read('pos.config', config, [
              'minimal_employee_ids',
              'advanced_employee_ids',
            ], context),
          ]);
          final employee = relation(user['employee_id']);
          if (employee != null) {
            allowed =
                ids(roles['advanced_employee_ids']).contains(employee) ||
                !ids(roles['minimal_employee_ids']).contains(employee);
          }
        } on OdooError catch (error) {
          if (error.status != 403) rethrow;
        }
      }
    }
    PosRecord? globalProduct;
    if (settings['module_pos_discount'] == true) {
      try {
        final global = await read('pos.config', config, [
          'iface_discount',
          'discount_product_id',
          'discount_pc',
        ], context);
        final id = relation(global['discount_product_id']);
        if (global['iface_discount'] == true && id != null) {
          globalProduct = {
            'id': id,
            'name': (global['discount_product_id'] as List).last,
            'default': global['discount_pc'],
          };
        }
      } on OdooError catch (error) {
        if (error.status != 403 && !error.message.contains('iface_discount')) {
          rethrow;
        }
      }
    }
    final defaultList = relation(settings['pricelist_id']);
    return {
      'allowed': allowed,
      'line_discount': allowed && settings['manual_discount'] == true,
      'order_discount_product': globalProduct,
      'default_list': defaultList,
      'pricelists': [
        ?defaultList,
        if (settings['use_pricelist'] == true)
          ...ids(
            settings['available_pricelist_ids'],
          ).where((id) => id != defaultList),
      ],
    };
  }

  Future<void> verifyOrderPricing(PosRecord order, int config) async {
    if (order['flu_refund_of'] != null) return;
    final chosen = order['receipt_manual_pricelist'] == true;
    final automatic = order['receipt_customer_pricelist'] == true;
    final global = order['receipt_order_discount_product'];
    final discounted = (order['lines'] as List? ?? []).any(
      (command) => number(command[2]['discount']) > 0,
    );
    if (!chosen && !automatic && !discounted && global == null) return;
    final access = await pricingAccess(config, order['company_id'] as int);
    if ((chosen && access['allowed'] != true) ||
        ((chosen || automatic) &&
            !ids(access['pricelists']).contains(order['pricelist_id'])) ||
        (discounted && access['line_discount'] != true) ||
        (global != null &&
            (access['allowed'] != true ||
                access['order_discount_product']?['id'] != global))) {
      throw const OdooError(
        'Tu usuario de Odoo no tiene permiso para aplicar esta tarifa o descuento.',
      );
    }
  }

  void close() {
    _closed = true;
    onSignInRequired = null;
    onRenewCredentials = null;
    _http.close(force: true);
  }

  Future<void> revokeAndClose() async {
    try {
      await call('res.users.apikeys', 'revoke', {'key': key});
    } catch (_) {
      // The server may restrict revocation or the key may already have expired.
    } finally {
      close();
    }
  }

  Future<PosRecord> userContext() async =>
      await call('res.users', 'context_get', {}) as PosRecord;

  Future<int> identity() async => (await userContext())['uid'] as int;

  Future<String?> receiptTimeFormat({String? language}) async {
    try {
      final lang = language ?? (await userContext())['lang'];
      if (lang is! String) return null;
      final formats = await search(
        'res.lang',
        ['time_format'],
        domain: [
          ['code', '=', lang],
        ],
      );
      return formats.singleOrNull?['time_format'] as String?;
    } on OdooError {
      return null;
    }
  }

  Future<List<PosRecord>> search(
    String model,
    List<String> fields, {
    List<Object> domain = const [],
    PosRecord context = const {},
    String order = 'id',
  }) async {
    const pageSize = 200;
    final result = <PosRecord>[];
    while (true) {
      final page = rows(
        await call(model, 'search_read', {
          'domain': domain,
          'fields': fields,
          'limit': pageSize,
          'offset': result.length,
          'order': order,
          'context': context,
        }),
      );
      result.addAll(page);
      if (page.length < pageSize) return result;
    }
  }

  Future<PosRecord> read(
    String model,
    int id,
    List<String> fields, [
    PosRecord context = const {},
  ]) async {
    return rows(
      await call(model, 'read', {
        'ids': [id],
        'fields': fields,
        'context': context,
      }),
    ).single;
  }

  Future<List<PosRecord>> configurations() =>
      search('pos.config', ['name', 'current_session_id']);

  Future<List<PosRecord>> recentOrders(
    Catalog catalog, {
    String? ticket,
    String? uuid,
  }) async {
    final context = {
      'allowed_company_ids': [catalog.company],
    };
    return rows(
      await call('pos.order', 'search_read', {
        'domain': [
          ['config_id', '=', catalog.config],
          [
            'state',
            'in',
            ['paid', 'done', 'invoiced'],
          ],
          if (uuid != null) ['uuid', '=', uuid],
          if (ticket != null) ...[
            '|',
            ['name', 'ilike', ticket],
            ['pos_reference', 'ilike', ticket],
          ],
        ],
        'fields': [
          'name',
          'uuid',
          'date_order',
          'amount_total',
          'amount_paid',
          'amount_return',
          'amount_tax',
          'lines',
          'account_move',
          'pos_reference',
          'user_id',
          'partner_id',
          'payment_ids',
          'has_refundable_lines',
        ],
        'order': 'date_order desc, id desc',
        'limit': 100,
        'context': context,
      }),
    );
  }

  Future<PosRecord> receipt(Catalog catalog, PosRecord order) async {
    final lines = rows(
      await call('pos.order.line', 'read', {
        'ids': order['lines'],
        'fields': [
          'full_product_name',
          'qty',
          'price_unit',
          'discount',
          'price_subtotal_incl',
          'product_uom_id',
        ],
        'context': {
          'allowed_company_ids': [catalog.company],
        },
      }),
    );
    final payments = rows(
      await call('pos.payment', 'read', {
        'ids': order['payment_ids'],
        'fields': ['payment_method_id', 'amount', 'is_change'],
        'context': {
          'allowed_company_ids': [catalog.company],
        },
      }),
    );
    PosRecord rounding = {};
    if (catalog.data['rounding'] != null) {
      try {
        rounding =
            await call('pos.order', 'flupos_receipt_rounding', {
                  'ids': [order['id']],
                  'context': {
                    'allowed_company_ids': [catalog.company],
                  },
                })
                as PosRecord;
      } on OdooError catch (error) {
        if (error.status != 404 &&
            !error.message.contains('flupos_receipt_rounding')) {
          rethrow;
        }
        final total = number(order['amount_total']);
        final paid = payments.fold<double>(
          0,
          (sum, line) => sum + number(line['amount']),
        );
        if (catalog.data['cash_only'] == true) {
          rounding = {
            'receipt_before_rounding': total,
            'receipt_rounding': roundTo(paid - total, catalog.precision),
          };
        }
      }
    }
    return {
      ...order,
      ...rounding,
      'receipt_customer': await receiptCustomer(catalog, order['partner_id']),
      'receipt_payments': payments,
      'lines': [
        for (final line in lines) [0, 0, line],
      ],
    };
  }

  Future<PosRecord?> receiptCustomer(Catalog catalog, Object? partner) async {
    final id = relation(partner);
    if (id == null) return null;
    final fallback =
        rows(
          catalog.data['customers'] ?? [],
        ).where((row) => row['id'] == id).firstOrNull ??
        {'name': (partner as List).last};
    try {
      final matches = await search(
        'res.partner',
        await _supportedReceiptCustomerFields(catalog.company),
        domain: [
          ['id', '=', id],
        ],
        context: {
          'allowed_company_ids': [catalog.company],
          'active_test': false,
        },
      );
      return matches.singleOrNull ?? fallback;
    } on OdooError catch (error) {
      if (error.status != 403) rethrow;
      return fallback;
    }
  }

  Future<List<String>> _supportedReceiptCustomerFields(int company) async {
    try {
      final available =
          await call('res.partner', 'fields_get', {
                'allfields': [_customerIdType],
                'attributes': ['type'],
                'context': {
                  'allowed_company_ids': [company],
                },
              })
              as PosRecord;
      if (available.containsKey(_customerIdType)) {
        return [...receiptCustomerFields, _customerIdType];
      }
    } on OdooError catch (error) {
      if (error.status != 403) rethrow;
    }
    return receiptCustomerFields;
  }

  Future<List<PosRecord>> _catalogCustomers(
    int company,
    PosRecord context,
  ) async => search(
    'res.partner',
    [
      ...await _supportedReceiptCustomerFields(company),
      'property_product_pricelist',
      'fiscal_position_id',
    ],
    domain: [
      [
        'company_id',
        'in',
        [false, company],
      ],
    ],
    context: context,
  );

  Future<PosRecord> prepareCashRefund({
    required int company,
    required int config,
    required Iterable<int> cashMethods,
    required int id,
  }) async {
    if (!await canCreateOrders(company)) {
      throw const OdooError(
        'Tu usuario de Odoo no tiene permisos para registrar devoluciones.',
      );
    }
    final context = {
      'allowed_company_ids': [company],
    };
    final original = await read('pos.order', id, [
      'config_id',
      'state',
      'is_refund',
      'account_move',
      'partner_id',
      'pricelist_id',
      'fiscal_position_id',
      'lines',
      'payment_ids',
    ], context);
    if (relation(original['config_id']) != config ||
        !['paid', 'done'].contains(original['state']) ||
        original['is_refund'] == true ||
        original['account_move'] != false ||
        original['fiscal_position_id'] != false) {
      throw const OdooError('Gestiona la devolución de este pedido en Odoo.');
    }
    final payments = rows(
      await call('pos.payment', 'read', {
        'ids': original['payment_ids'],
        'fields': ['payment_method_id', 'is_change'],
        'context': context,
      }),
    ).where((p) => p['is_change'] != true).toList();
    final method = payments.singleOrNull;
    if (method == null ||
        !cashMethods.contains(relation(method['payment_method_id']))) {
      throw const OdooError(
        'Gestiona los pagos digitales o mixtos desde Odoo.',
      );
    }
    final lines =
        rows(
              await call('pos.order.line', 'read', {
                'ids': original['lines'],
                'context': context,
                'fields': [
                  'product_id',
                  'product_uom_id',
                  'full_product_name',
                  'qty',
                  'price_unit',
                  'price_subtotal',
                  'price_subtotal_incl',
                  'discount',
                  'tax_ids',
                  'refunded_qty',
                  'pack_lot_ids',
                  'combo_line_ids',
                  'combo_parent_id',
                  'custom_attribute_value_ids',
                ],
              }),
            )
            .where(
              (line) =>
                  refundableQuantity(line) > 0 &&
                  ids(line['pack_lot_ids']).isEmpty &&
                  ids(line['combo_line_ids']).isEmpty &&
                  relation(line['combo_parent_id']) == null &&
                  ids(line['custom_attribute_value_ids']).isEmpty,
            )
            .toList();
    if (lines.isEmpty) {
      throw const OdooError(
        'No hay productos disponibles para devolver desde FluPos.',
      );
    }
    return {
      ...original,
      'refund_lines': lines,
      'refund_method': relation(method['payment_method_id']),
    };
  }

  Future<PosRecord> catalogChanges(int config, int? after) async {
    return await call(
          'pos.config',
          'flupos_catalog_changes',
          {'config_id': config, 'after': after},
          responseTimeout: const Duration(seconds: 32),
        )
        as PosRecord;
  }

  Future<Catalog> refreshProducts(Catalog current, List<int> changed) async {
    final data = current.data;
    if (!data.containsKey('available_categories')) {
      return catalog(current.config);
    }
    final products = await _catalogProductRows(
      current.company,
      ids(data['available_categories']),
      changed: changed,
    );
    final refreshed = await _catalogProducts(
      products,
      current.company,
      data['stock_location'] as int?,
      {for (final row in rows(data['product_taxes'])) row['id']: row},
      {
        for (final row in rows(data['product_category_paths']))
          row['id']: row['parent_path'],
      },
    );
    final byId = {
      for (final product in current.products) product['id']: product,
    };
    for (final id in changed) {
      byId.remove(id);
    }
    for (final product in refreshed) {
      byId[product['id']] = product;
    }
    return Catalog({...data, 'products': byId.values.toList()});
  }

  Future<Catalog> refreshStock(Catalog current, List<int> changed) async {
    final location = current.data['stock_location'] as int?;
    if (location == null) return current;
    final productIds = changed.toSet();
    final inventory = await _catalogInventory(current.company, location, [
      for (final product in current.products)
        if (productIds.contains(product['id']) &&
            product['is_storable'] == true)
          product['id'] as int,
    ]);
    if (inventory.isEmpty) return current;
    return Catalog({
      ...current.data,
      'products': [
        for (final product in current.products)
          if (inventory.containsKey(product['id']))
            {...product, 'qty_available': inventory[product['id']]}
          else
            product,
      ],
    });
  }

  Future<Map<int, num>> _catalogInventory(
    int company,
    int? location,
    List<int> products,
  ) async {
    if (location == null || products.isEmpty) return {};
    try {
      final stock = await search(
        'product.product',
        ['qty_available'],
        domain: [
          ['id', 'in', products],
        ],
        context: {
          'allowed_company_ids': [company],
          'location': location,
        },
      );
      return {
        for (final item in stock)
          if (item['qty_available'] case final num quantity)
            item['id'] as int: quantity,
      };
    } on OdooError catch (error) {
      if (error.status != 403) rethrow;
      return {};
    }
  }

  Future<List<PosRecord>> _catalogProductRows(
    int company,
    List<int> available, {
    List<int>? changed,
    String? barcode,
  }) async {
    final optionalFields = await _productImageFields.putIfAbsent(
      company,
      () async {
        try {
          final available = await call('product.product', 'fields_get', {
            'allfields': ['color_hex'],
            'attributes': ['type'],
            'context': {
              'allowed_company_ids': [company],
            },
          });
          if (available is Map &&
              available['color_hex'] is Map &&
              available['color_hex']['type'] == 'char') {
            return ['color_hex'];
          }
        } on OdooSignInRequired {
          rethrow;
        } on OdooError {
          // Optional styling must not require installing a server addon or
          // granting cashiers access to its configuration.
        }
        return <String>[];
      },
    );
    return search(
      'product.product',
      [
        'display_name',
        'name',
        'pos_sequence',
        'is_favorite',
        'lst_price',
        'standard_price',
        'taxes_id',
        'pos_categ_ids',
        'tracking',
        'to_weight',
        'uom_id',
        'type',
        'product_tmpl_id',
        'categ_id',
        'default_code',
        'barcode',
        'attribute_line_ids',
        if (barcode == null) 'image_128',
        ...optionalFields,
        'is_storable',
      ],
      domain: [
        if (barcode == null)
          ['available_in_pos', '=', true]
        else ...[
          ['active', '=', true],
          ['barcode', '=', barcode],
        ],
        ['sale_ok', '=', true],
        [
          'company_id',
          'in',
          [false, company],
        ],
        if (barcode == null && available.isNotEmpty)
          ['pos_categ_ids', 'child_of', available],
        if (changed != null) ['id', 'in', changed],
      ],
      context: {
        'allowed_company_ids': [company],
      },
    );
  }

  Future<PosRecord?> productByBarcode(Catalog current, String barcode) async {
    final company = current.company;
    final matches = await _catalogProductRows(company, [], barcode: barcode);
    if (matches.isEmpty) return null;
    if (matches.length > 1) {
      throw const OdooError(
        'El código de barras corresponde a varios productos.',
      );
    }
    final item = matches.single;
    final taxes = {
      for (final row in rows(current.data['product_taxes'] ?? []))
        row['id']: row,
    };
    final categoryPaths = {
      for (final row in rows(current.data['product_category_paths'] ?? []))
        row['id']: row['parent_path'],
    };
    final missingTaxes = ids(
      item['taxes_id'],
    ).where((id) => !taxes.containsKey(id)).toList();
    final category = relation(item['categ_id']);
    final context = {
      'allowed_company_ids': [company],
    };
    if (missingTaxes.isNotEmpty) {
      final taxRows = await search(
        'account.tax',
        ['amount', 'amount_type', 'price_include', 'include_base_amount'],
        domain: [
          ['id', 'in', missingTaxes],
          ['company_id', '=', company],
        ],
        context: {...context, 'active_test': false},
      );
      for (final tax in taxRows) {
        taxes[tax['id']] = tax;
      }
    }
    if (category != null && !categoryPaths.containsKey(category)) {
      final record = await read('product.category', category, [
        'parent_path',
      ], context);
      categoryPaths[category] = record['parent_path'];
    }
    return (await _catalogProducts(
      matches,
      company,
      null,
      taxes,
      categoryPaths,
    )).single;
  }

  Future<List<PosRecord>> _catalogProducts(
    List<PosRecord> productRows,
    int company,
    int? stockLocation,
    Map<dynamic, PosRecord> taxById,
    Map<dynamic, dynamic> categoryPaths,
  ) async {
    final context = {
      'allowed_company_ids': [company],
    };
    final weightedUnits = {
      for (final item in productRows)
        if (item['to_weight'] == true && relation(item['uom_id']) != null)
          relation(item['uom_id'])!,
    };
    final unitRounding = <int, double>{};
    if (weightedUnits.isNotEmpty) {
      try {
        final units = await search(
          'uom.uom',
          ['rounding'],
          domain: [
            ['id', 'in', weightedUnits.toList()],
          ],
          context: context,
        );
        for (final unit in units) {
          unitRounding[unit['id'] as int] = number(unit['rounding']);
        }
      } on OdooError {
        // Some cashiers can read products but cannot read unit settings.
      }
    }
    final inventory = await _catalogInventory(company, stockLocation, [
      for (final item in productRows)
        if (item['is_storable'] == true) item['id'] as int,
    ]);
    final products = <PosRecord>[];
    for (final item in productRows) {
      final taxList = ids(item['taxes_id']).where(taxById.containsKey).toList();
      final tax = taxList.length == 1 ? taxById[taxList.single] : null;
      final unsupported =
          item['tracking'] != 'none' ||
          item['type'] == 'combo' ||
          taxList.length > 1 ||
          (tax != null &&
              (tax['amount_type'] != 'percent' ||
                  number(tax['amount']) < 0 ||
                  tax['include_base_amount'] == true));
      products.add({
        ...item,
        'uom_rounding': unitRounding[relation(item['uom_id'])],
        'qty_available': inventory[item['id']],
        'category_path':
            (categoryPaths[relation(item['categ_id'])] as String? ?? '')
                .split('/')
                .map(int.tryParse)
                .whereType<int>()
                .toList(),
        'tax': tax,
        'unsupported': unsupported,
      });
    }

    return products;
  }

  Future<Catalog> catalog(int configId) async {
    _productImageFields.clear();
    final config = await read('pos.config', configId, [
      'name',
      'current_session_id',
      'company_id',
      'currency_id',
      ..._pricingFields,
      'payment_method_ids',
      'default_fiscal_position_id',
      'fiscal_position_ids',
      'iface_available_categ_ids',
      'limit_categories',
      'iface_group_by_categ',
      'cash_rounding',
      'rounding_method',
      'only_round_cash_method',
      'restrict_price_control',
      'invoice_journal_id',
      'picking_type_id',
      'tip_product_id',
      'receipt_header',
      'receipt_footer',
    ]);
    final sessionId = relation(config['current_session_id']) ?? 0;
    if (config['default_fiscal_position_id'] != false ||
        config['invoice_journal_id'] == false) {
      throw const OdooError(
        'La caja requiere un diario de ventas y una posición fiscal predeterminada vacía.',
      );
    }
    final company = relation(config['company_id'])!;
    final pricelist = relation(config['pricelist_id']);
    final currencyId = relation(config['currency_id'])!;
    final context = <String, dynamic>{
      'allowed_company_ids': [company],
    };
    final roundingId = relation(config['rounding_method']);
    int? stockLocation;
    final pickingType = relation(config['picking_type_id']);
    if (pickingType != null) {
      try {
        final picking = await read('stock.picking.type', pickingType, [
          'default_location_src_id',
        ], context);
        stockLocation = relation(picking['default_location_src_id']);
      } on OdooError {
        // A cashier can have access to the catalog without inventory access.
      }
    }
    final available = config['limit_categories'] == true
        ? ids(config['iface_available_categ_ids'])
        : <int>[];
    final results = await Future.wait([
      read('res.currency', currencyId, [
        'name',
        'rounding',
        'decimal_places',
        'symbol',
        'position',
      ]),
      read('res.company', company, ['tax_calculation_rounding_method']),
      _catalogProductRows(company, available),
      search('pos.category', [
        'name',
        'parent_id',
        'sequence',
        'color',
        'image_128',
      ], order: 'sequence, name, id'),
      _catalogCustomers(company, context),
      search(
        'pos.payment.method',
        ['name', 'type', 'use_payment_terminal', 'split_transactions'],
        domain: [
          ['id', 'in', ids(config['payment_method_ids'])],
        ],
        context: context,
      ),
      search(
        'account.tax',
        ['amount', 'amount_type', 'price_include', 'include_base_amount'],
        domain: [
          ['company_id', '=', company],
        ],
        context: {...context, 'active_test': false},
      ),
      search('product.category', ['parent_path']),
      pricingAccess(configId, company, settings: config),
      if (config['cash_rounding'] == true && roundingId != null)
        read('account.cash.rounding', roundingId, [
          'rounding',
          'rounding_method',
        ])
      else
        Future.value(null),
    ]);
    final currency = results[0] as PosRecord;
    final productRows = rows(results[2]);
    PosRecord companyInfo = {};
    Object? cashier;
    String? receiptTimeFormat;
    try {
      final user = await userContext();
      receiptTimeFormat = await this.receiptTimeFormat(
        language: user['lang'] as String?,
      );
      cashier = (await read('res.users', user['uid'] as int, ['name']))['name'];
    } on OdooError {
      // Odoo can still return the cashier on the synchronized order.
    }
    try {
      companyInfo = await read('res.company', company, [
        ...receiptContactFields,
        'logo_web',
        'website',
        'country_code',
      ], context);
      final countryId = relation(companyInfo['country_id']);
      if (countryId != null) {
        final country = await read('res.country', countryId, ['vat_label']);
        companyInfo['vat_label'] = country['vat_label'];
      }
    } on OdooError {
      // The receipt can use the POS name if company details are restricted.
    }
    final pricing = results[8] as PosRecord;
    final (pricelists, rules) = await _loadPricelists(
      ids(pricing['pricelists']),
      currencyId,
      context,
    );
    if (pricelist != null && !rules.containsKey('$pricelist')) {
      throw const OdooError('La tarifa debe usar la moneda de la caja.');
    }
    final taxById = {for (final tax in rows(results[6])) tax['id']: tax};
    final categoryPaths = {
      for (final category in rows(results[7]))
        category['id']: category['parent_path'],
    };
    final methods = rows(results[5])
        .where(
          (m) =>
              ['cash', 'bank'].contains(m['type']) &&
              m['use_payment_terminal'] == false &&
              m['split_transactions'] == false,
        )
        .toList();
    if (methods.isEmpty) {
      throw const OdooError('Configura efectivo o un método manual en Odoo.');
    }
    return Catalog({
      'config': configId,
      'session': sessionId,
      'session_closed':
          await sessionState(sessionId, configId, company) != 'opened',
      'name': config['name'],
      'company': company,
      'currency': currency['name'],
      'can_sell': await canCreateOrders(company),
      'can_set_price': await canChangePrices(
        configId,
        company,
        restricted: config['restrict_price_control'] != false,
      ),
      'receipt_company': companyInfo,
      'receipt_cashier': cashier,
      'receipt_time_format': ?receiptTimeFormat,
      'receipt_header': config['receipt_header'],
      'catalog_order_version': 2,
      'group_products_by_category': config['iface_group_by_categ'] == true,
      'receipt_footer': config['receipt_footer'],
      'decimals': currency['decimal_places'],
      'symbol': currency['symbol'],
      'symbol_position': currency['position'],
      'precision': currency['rounding'],
      'pricelist': pricelist,
      'pricelists': pricelists,
      'available_pricelists': ids(pricing['pricelists']),
      'can_select_pricelist': pricing['allowed'] == true,
      'can_discount_line': pricing['line_discount'],
      'can_discount_order':
          pricing['allowed'] == true &&
          pricing['order_discount_product'] != null,
      'order_discount_product': pricing['order_discount_product'],
      'tip_product': relation(config['tip_product_id']),
      'available_fiscal_positions': ids(config['fiscal_position_ids']),
      'products': await _catalogProducts(
        productRows,
        company,
        stockLocation,
        taxById,
        categoryPaths,
      ),
      'stock_location': stockLocation,
      'available_categories': available,
      'product_taxes': rows(results[6]),
      'product_category_paths': rows(results[7]),
      'categories': results[3],
      'category_images_version': 1,
      'product_image_color_version': 1,
      'receipt_customer_fields_version': 1,
      'customers': results[4],
      'methods': methods,
      'pricelist_rules': rules,
      'rounding': results[9],
      'cash_only': config['only_round_cash_method'],
      'global_tax':
          (results[1] as PosRecord)['tax_calculation_rounding_method'] ==
          'round_globally',
    });
  }

  Future<(List<PosRecord>, PosRecord)> _loadPricelists(
    List<int> configured,
    int currency,
    PosRecord context,
  ) async {
    final rules = <String, dynamic>{};
    final available = <PosRecord>[];
    var remaining = configured.toSet();
    final loaded = <int>{};
    while (remaining.isNotEmpty) {
      loaded.addAll(remaining);
      final lists = await search(
        'product.pricelist',
        ['name'],
        domain: [
          ['id', 'in', remaining.toList()],
          ['currency_id', '=', currency],
        ],
        context: context,
        order: 'sequence, id',
      );
      final listIds = [for (final list in lists) list['id'] as int];
      available.addAll(lists.where((list) => configured.contains(list['id'])));
      if (listIds.isEmpty) break;
      for (final id in listIds) {
        rules['$id'] = <PosRecord>[];
      }
      final items = await search(
        'product.pricelist.item',
        [
          'pricelist_id',
          'product_id',
          'product_tmpl_id',
          'categ_id',
          'min_quantity',
          'date_start',
          'date_end',
          'compute_price',
          'fixed_price',
          'base',
          'base_pricelist_id',
          'percent_price',
          'price_discount',
          'price_markup',
          'price_round',
          'price_surcharge',
          'price_min_margin',
          'price_max_margin',
        ],
        domain: [
          ['pricelist_id', 'in', listIds],
        ],
        order: 'applied_on, min_quantity desc, categ_id desc, id desc',
        context: context,
      );
      for (final item in items) {
        (rules['${relation(item['pricelist_id'])}'] as List<PosRecord>).add(
          item,
        );
      }
      remaining = {
        for (final item in items)
          if (relation(item['base_pricelist_id']) case final int id) id,
      }.difference(loaded);
    }
    return (available, rules);
  }

  Future<PosRecord?> send(
    PosRecord order,
    int config,
    double precision, {
    bool reviewOnly = false,
    String? knownSessionState,
  }) async {
    final context = <String, dynamic>{
      'allowed_company_ids': [order['company_id']],
    };
    final domain = [
      ['uuid', '=', order['uuid']],
    ];
    final fields = [
      'name',
      'pos_reference',
      'user_id',
      'state',
      'config_id',
      'session_id',
      'date_order',
      'amount_total',
      'amount_paid',
      'amount_return',
      'amount_tax',
      'partner_id',
      'pricelist_id',
      'lines',
      'payment_ids',
    ];
    final state =
        knownSessionState ??
        await sessionState(
          order['session_id'] as int,
          config,
          order['company_id'] as int,
        );
    Future<List<PosRecord>> findOrder() =>
        search('pos.order', fields, domain: domain, context: context);
    var matches = await findOrder();
    if (matches.isEmpty) {
      if (reconciliationExpired(order, DateTime.now())) {
        throw const SaleReconciliationExpired();
      }
      if (state != 'opened') throw const SessionClosed();
      if (reviewOnly) return null;
      await verifyOrderPricing(order, config);
      if (order['flu_refund_of'] case final int original) {
        final source = await prepareCashRefund(
          company: order['company_id'] as int,
          config: config,
          cashMethods: [
            (order['payment_ids'] as List).single[2]['payment_method_id']
                as int,
          ],
          id: original,
        );
        final quantities = <int, double>{};
        for (final command in order['lines'] as List) {
          final line = command[2] as PosRecord;
          final id = line['refunded_orderline_id'] as int;
          quantities.update(
            id,
            (qty) => qty - number(line['qty']),
            ifAbsent: () => -number(line['qty']),
          );
        }
        if (!validRefundQuantities(source, quantities)) {
          throw const OdooError(
            'Las cantidades disponibles para devolver cambiaron. Revisa el pedido.',
          );
        }
      }
      final wireOrder =
          {...order, 'amount_return': -number(order['amount_return'])}
            ..remove('flu_refund_of')
            ..remove('receipt_method')
            ..remove('receipt_payments')
            ..remove('receipt_rounding')
            ..remove('receipt_before_rounding')
            ..remove('receipt_local_code')
            ..remove('receipt_remote_name')
            ..remove('receipt_customer')
            ..remove('receipt_cashier')
            ..remove('receipt_original_date')
            ..remove('receipt_sold_without_session')
            ..remove('receipt_product_units')
            ..remove('receipt_manual_pricelist')
            ..remove('receipt_customer_pricelist')
            ..remove('receipt_order_discount_product');
      try {
        await call('pos.order', 'sync_flupos_order', {
          'order': wireOrder,
          'config_id': config,
          'context': context,
        });
      } on SessionClosed {
        matches = await findOrder();
        if (matches.isEmpty) rethrow;
      }
      if (matches.isEmpty) matches = await findOrder();
    }
    final saved = matches.singleOrNull;
    bool same(Object? first, Object? second) =>
        (number(first) - number(second)).abs() < precision / 2;
    if (saved == null ||
        !['paid', 'done', 'invoiced'].contains(saved['state']) ||
        relation(saved['config_id']) != config ||
        relation(saved['session_id']) != order['session_id'] ||
        saved['date_order'] != order['date_order'] ||
        !same(saved['amount_total'], order['amount_total']) ||
        !same(saved['amount_paid'], order['amount_paid']) ||
        !same(saved['amount_return'], order['amount_return']) ||
        !same(saved['amount_tax'], order['amount_tax']) ||
        relation(saved['partner_id']) !=
            (order['partner_id'] == false ? null : order['partner_id']) ||
        ((order['receipt_manual_pricelist'] == true ||
                order['receipt_customer_pricelist'] == true) &&
            relation(saved['pricelist_id']) != order['pricelist_id'])) {
      throw const OdooError('Odoo devolvió un pedido que requiere revisión.');
    }
    final details = await Future.wait([
      call('pos.order.line', 'read', {
        'ids': saved['lines'],
        'fields': [
          'uuid',
          'product_id',
          'qty',
          'price_unit',
          'discount',
          'refunded_orderline_id',
        ],
        'context': context,
      }),
      call('pos.payment', 'read', {
        'ids': saved['payment_ids'],
        'fields': ['uuid', 'amount', 'payment_method_id', 'is_change'],
        'context': context,
      }),
    ]);
    final remoteLines = rows(details[0]);
    final remotePayments = rows(details[1]);
    final lines = (order['lines'] as List)
        .map((command) => command[2] as PosRecord)
        .toList();
    final payments = (order['payment_ids'] as List)
        .map((command) => command[2] as PosRecord)
        .toList();
    final change = number(order['amount_return']);
    final receipts = remotePayments
        .where((p) => p['is_change'] != true)
        .toList();
    final returns = remotePayments
        .where((p) => p['is_change'] == true)
        .toList();
    if (remoteLines.length != lines.length ||
        !lines.every(
          (line) => remoteLines.any(
            (remote) =>
                remote['uuid'] == line['uuid'] &&
                relation(remote['product_id']) == line['product_id'] &&
                relation(remote['refunded_orderline_id']) ==
                    line['refunded_orderline_id'] &&
                (number(remote['qty']) - number(line['qty'])).abs() < .000001 &&
                (number(remote['discount']) - number(line['discount'])).abs() <
                    .000001 &&
                (number(remote['price_unit']) - number(line['price_unit']))
                        .abs() <
                    0.000001,
          ),
        ) ||
        receipts.length != payments.length ||
        !payments.every(
          (payment) => receipts.any(
            (receipt) =>
                receipt['uuid'] == payment['uuid'] &&
                relation(receipt['payment_method_id']) ==
                    payment['payment_method_id'] &&
                same(receipt['amount'], payment['amount']),
          ),
        ) ||
        (change == 0
            ? returns.isNotEmpty
            : returns.length != 1 ||
                  !same(returns.single['amount'], -change))) {
      throw const OdooError('Las líneas o el pago de Odoo requieren revisión.');
    }
    return saved;
  }

  Future<String?> sessionState(int session, int config, int company) async {
    if (session == 0) return null;
    final matches = await search(
      'pos.session',
      ['state'],
      domain: [
        ['id', '=', session],
        ['config_id', '=', config],
      ],
      context: {
        'allowed_company_ids': [company],
      },
    );
    return matches.singleOrNull?['state'] as String?;
  }

  Future<int?> currentSession(int config) async => relation(
    (await read('pos.config', config, [
      'current_session_id',
    ]))['current_session_id'],
  );
}
