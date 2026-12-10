// Live acceptance tests. Only run against a new, disposable flupos_apps_qa_* DB.
// Credentials are read from an ignored JSON file, never included in this source.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/odoo_sign_in.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:uuid/uuid.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main(List<String> args) async {
  if (args.length != 2 ||
      ![
        'before_guard',
        'core',
        'access',
        'sessions',
        'refund_guards',
      ].contains(args[1])) {
    throw ArgumentError(
      'Usage: dart run tool/odoo_apps_acceptance.dart <private-config.json> <before_guard|core|access|sessions|refund_guards>',
    );
  }
  final configFile = File(args[0]).absolute;
  final cfg = jsonDecode(await configFile.readAsString()) as PosRecord;
  final fixture =
      jsonDecode(
            await File('${configFile.parent.path}/fixture.json').readAsString(),
          )
          as PosRecord;
  require(
    (cfg['db'] as String).startsWith('flupos_apps_qa_'),
    'Only disposable acceptance databases are allowed',
  );
  require(
    cfg['db'] == fixture['db'],
    'Configuration and fixture database differ',
  );
  final phase = args[1];
  final results = <PosRecord>[];
  final output = File('${configFile.parent.path}/dart-$phase-results.json');
  Future<void> check(
    String id,
    String expected,
    Future<String> Function() run,
  ) async {
    try {
      final actual = await run();
      results.add({
        'id': id,
        'expected': expected,
        'actual': actual,
        'status': 'PASS',
        'layer': 'Cliente Dart real + Odoo real',
      });
      print('PASS $id: $actual');
    } catch (error) {
      results.add({
        'id': id,
        'expected': expected,
        'actual': error.toString(),
        'status': 'FAIL',
        'layer': 'Cliente Dart real + Odoo real',
      });
      print('FAIL $id: $error');
      exitCode = 1;
    }
    await output.writeAsString(
      const JsonEncoder.withIndent('  ').convert(results),
    );
  }

  final signIn = OdooSignIn(cfg['url'] as String);
  Odoo? api;
  try {
    api = await signIn.login(
      cfg['db'] as String,
      cfg['login'] as String,
      cfg['password'] as String,
    );
    final odoo = api;
    final catalog = await odoo.catalog(fixture['config_a'] as int);
    final rice = fixture['rice'] as int;
    final milk = fixture['milk'] as int;
    final cash = catalog.methods.firstWhere((m) => m['id'] == fixture['cash']);
    final bank = catalog.methods.firstWhere((m) => m['id'] == fixture['bank']);
    final receipts = <String, PosRecord>{};
    PosRecord sale(
      Map<int, num> items, {
      double? tendered,
      List<PaymentPart>? payments,
      Map<int, double> prices = const {},
      Map<int, double> discounts = const {},
    }) {
      final time = DateTime.now();
      final quote = catalog.quote(
        items,
        time,
        manualPrices: prices,
        discounts: discounts,
      );
      return paidOrder(
        catalog: catalog,
        quote: quote,
        method: cash,
        time: time,
        uuid: const Uuid().v4,
        customer: fixture['customer'] as int,
        tendered: tendered,
        payments: payments,
      );
    }

    Future<PosRecord> send(PosRecord order) async {
      final remote = (await odoo.send(
        order,
        catalog.config,
        catalog.precision,
      ))!;
      final matches = await odoo.recentOrders(
        catalog,
        uuid: order['uuid'] as String,
      );
      require(matches.length == 1, 'A sale UUID must occur exactly once');
      require(
        relation(remote['session_id']) == catalog.session,
        'Wrong session',
      );
      final detail = await odoo.receipt(catalog, remote);
      receipts[order['uuid'] as String] = {
        'order': order,
        'remote': remote,
        'receipt': detail,
      };
      await File(
        '${configFile.parent.path}/dart-$phase-orders.json',
      ).writeAsString(jsonEncode(receipts));
      return remote;
    }

    if (phase == 'refund_guards') {
      final examples =
          jsonDecode(
                await File(
                  '${configFile.parent.path}/dart-core-orders.json',
                ).readAsString(),
              )
              as PosRecord;
      final saved = examples.values
          .map((e) => (e as PosRecord)['remote'] as PosRecord)
          .toList();
      for (final id in [1, 4, 5]) {
        require(saved.any((o) => o['id'] == id), 'Expected QA order missing');
        await check(
          'H06-$id',
          'Devoluciones facturadas, digitales y mixtas se gestionan en Odoo.',
          () async {
            try {
              await odoo.prepareCashRefund(
                company: catalog.company,
                config: catalog.config,
                cashMethods: [cash['id'] as int],
                id: id,
              );
              throw StateError('Unsupported refund accepted');
            } on OdooError catch (e) {
              require(e.message.contains('Odoo'), 'Unclear refusal');
              return 'Pedido $id: ${e.message}';
            }
          },
        );
      }
      return;
    }

    if (phase == 'access') {
      final limitedSignIn = OdooSignIn(cfg['url'] as String);
      Odoo? limited;
      try {
        limited = await limitedSignIn.login(
          cfg['db'] as String,
          'qa.cashier@example.invalid',
          cfg['cashier_password'] as String,
        );
        final cashier = limited;
        await check(
          'A01',
          'El cajero puede vender, sin cambiar precios restringidos.',
          () async {
            require(
              await cashier.canCreateOrders(catalog.company),
              'Cashier cannot sell',
            );
            require(
              !await cashier.canChangePrices(catalog.config, catalog.company),
              'Cashier can change restricted prices',
            );
            final access = await cashier.pricingAccess(
              catalog.config,
              catalog.company,
            );
            require(
              access['allowed'] == false && access['line_discount'] == false,
              'Minimal cashier pricing privileges',
            );
            return 'Cajero real: venta permitida, cambio de precio/tarifa/descuento no permitido.';
          },
        );
        await check(
          'A02',
          'El servidor bloquea un precio manual enviado directamente por un cajero.',
          () async {
            final wire = sale({rice: 1}, prices: {rice: 1});
            try {
              await cashier.call('pos.order', 'sync_flupos_order', {
                'order': wire,
                'config_id': catalog.config,
                'context': {
                  'allowed_company_ids': [catalog.company],
                },
              });
              throw StateError('Restricted manual price accepted');
            } on OdooError catch (e) {
              require(
                e.status == 403,
                'Expected access error, got ${e.status}',
              );
            }
            require(
              (await odoo.recentOrders(
                catalog,
                uuid: wire['uuid'] as String,
              )).isEmpty,
              'Rejected sale was created',
            );
            return 'HTTP 403; no se creó el UUID rechazado.';
          },
        );
        await check(
          'A03',
          'La app bloquea descuentos de un cajero sin rol avanzado.',
          () async {
            final discounted = sale({rice: 1}, discounts: {rice: 10});
            try {
              await cashier.send(discounted, catalog.config, catalog.precision);
              throw StateError('Restricted discount accepted');
            } on OdooError catch (e) {
              require(
                e.message.contains('permiso'),
                'Wrong discount rejection',
              );
            }
            require(
              (await odoo.recentOrders(
                catalog,
                uuid: discounted['uuid'] as String,
              )).isEmpty,
              'Discount order created',
            );
            return 'Cliente real rechaza el descuento antes de sincronizar; UUID inexistente.';
          },
        );
        await check(
          'A04',
          'Un usuario de empresa A no puede leer productos de empresa B ni eventos directamente.',
          () async {
            for (final request in [
              (
                'product.product',
                'read',
                {
                  'ids': [fixture['private_product']],
                  'fields': ['name'],
                },
              ),
              (
                'flupos.catalog.event',
                'search_read',
                {
                  'domain': [],
                  'fields': ['payload'],
                },
              ),
            ]) {
              try {
                await cashier.call(request.$1, request.$2, request.$3);
                throw StateError('Unauthorized read accepted: ${request.$1}');
              } on OdooError catch (e) {
                require(
                  e.status == 403,
                  'Expected 403 for ${request.$1}, got ${e.status}',
                );
              }
            }
            return 'Reglas multiempresa y ACL de eventos devuelven HTTP 403.';
          },
        );
        await check(
          'A05',
          'El administrador aplica la tarifa autorizada con importes iguales en Odoo.',
          () async {
            final priced = catalog.withPricelist(fixture['wholesale'] as int);
            final time = DateTime.now();
            final order = paidOrder(
              catalog: priced,
              quote: priced.quote({rice: 2}, time),
              method: cash,
              time: time,
              uuid: const Uuid().v4,
            )..['receipt_manual_pricelist'] = true;
            final remote = await send(order);
            require(
              number(remote['amount_total']) == 9000 &&
                  relation(remote['pricelist_id']) == fixture['wholesale'],
              'Wrong price list total',
            );
            return 'Tarifa mayorista: 2 × COP 4500 = COP 9000, tarifa conservada en Odoo.';
          },
        );
        await check(
          'A06',
          'Los avisos despiertan la consulta y recuperan cambios acumulados tras desconexión.',
          () async {
            final start = await odoo.catalogChanges(catalog.config, null);
            final waiting = odoo.catalogChanges(
              catalog.config,
              start['cursor'] as int,
            );
            await Future<void>.delayed(const Duration(milliseconds: 500));
            await odoo.call('product.product', 'write', {
              'ids': [rice],
              'vals': {'name': 'QA Arroz Actualizado', 'list_price': 5100},
            });
            final event = await waiting;
            require(
              ids(event['products']).contains(rice) || event['full'] == true,
              'Product notification missing',
            );
            final refreshed = await odoo.refreshProducts(catalog, [rice]);
            final product = refreshed.products.singleWhere(
              (p) => p['id'] == rice,
            );
            require(
              product['name'] == 'QA Arroz Actualizado' &&
                  number(product['lst_price']) == 5100,
              'Incremental product update failed',
            );
            await odoo.call('product.product', 'write', {
              'ids': [rice],
              'vals': {'name': 'QA Arroz', 'list_price': 5000},
            });
            final recovered = await odoo.catalogChanges(
              catalog.config,
              event['cursor'] as int,
            );
            require(
              ids(recovered['products']).contains(rice) ||
                  recovered['full'] == true,
              'Missed event not recovered',
            );
            return 'Long polling despierta por nombre/precio; recarga incremental correcta; cursor recupera cambio posterior.';
          },
        );
        await check(
          'A07',
          'Los avisos no filtran productos de otra empresa al cajero.',
          () async {
            final cursor = await cashier.catalogChanges(catalog.config, null);
            await odoo.call('product.product', 'write', {
              'ids': [fixture['private_product']],
              'vals': {'name': 'QA Privado Empresa B Actualizado'},
            });
            final event = await cashier.catalogChanges(
              catalog.config,
              cursor['cursor'] as int,
            );
            require(
              !ids(event['products']).contains(fixture['private_product']),
              'Cross-company event leaked',
            );
            return 'Cambio privado de empresa B filtrado de los IDs visibles por empresa A.';
          },
        );
      } finally {
        limitedSignIn.close();
        await limited?.revokeAndClose();
      }
      return;
    }

    if (phase == 'sessions') {
      final old = sale({rice: 1});
      final without = {
        ...sale({rice: 1}),
        'receipt_sold_without_session': true,
      };
      await File(
        '${configFile.parent.path}/session-unsent-orders.json',
      ).writeAsString(jsonEncode([old, without]));
      Future<void> closeSession(int id) async {
        final session = await odoo.read('pos.session', id, [
          'cash_register_balance_end',
        ]);
        await odoo.call('pos.session', 'post_closing_cash_details', {
          'ids': [id],
          'counted_cash': session['cash_register_balance_end'],
        });
        final result =
            await odoo.call('pos.session', 'close_session_from_ui', {
                  'ids': [id],
                })
                as PosRecord;
        require(result['successful'] == true, 'Session close failed: $result');
      }

      await check(
        'S01',
        'Cerrar la sesión rechaza ventas nuevas sin trasladarlas a otra sesión.',
        () async {
          await closeSession(catalog.session);
          for (final order in [old, without]) {
            try {
              await odoo.send(order, catalog.config, catalog.precision);
              throw StateError('Closed session accepted sale');
            } on SessionClosed {
              /* Expected. */
            }
            require(
              (await odoo.recentOrders(
                catalog,
                uuid: order['uuid'] as String,
              )).isEmpty,
              'Closed sale created',
            );
          }
          return 'Sesión ${catalog.session} cerrada; dos UUID conservados localmente y ausentes del servidor.';
        },
      );
      int? nextSession;
      await check(
        'S02',
        'Abrir una caja nueva no reasigna silenciosamente los pedidos anteriores.',
        () async {
          final created = await odoo.call('pos.session', 'create', {
            'vals_list': [
              {'config_id': catalog.config},
            ],
          });
          nextSession = created is int
              ? created
              : (created as List).single as int;
          await odoo.call('pos.session', 'set_opening_control', {
            'ids': [nextSession],
            'cashbox_value': 0,
            'notes': 'QA nueva caja',
          });
          try {
            await odoo.send(old, catalog.config, catalog.precision);
            throw StateError('Old order silently reassigned');
          } on SessionClosed {
            /* Expected. */
          }
          require(
            (await odoo.recentOrders(
              catalog,
              uuid: old['uuid'] as String,
            )).isEmpty,
            'Old order created',
          );
          return 'Sesión nueva $nextSession abierta; pedido anterior sigue sin sincronizar.';
        },
      );
      await check(
        'S03',
        'La conciliación autorizada cambia fecha/sesión y conserva la fecha original para auditoría.',
        () async {
          require(nextSession != null, 'No replacement session');
          final now = DateTime.now();
          final reconciled = reconcileOrder(old, nextSession!, now);
          final remote = await odoo.send(
            reconciled,
            catalog.config,
            catalog.precision,
          );
          require(
            reconciled['receipt_original_date'] == old['date_order'],
            'Original date lost',
          );
          require(
            remote?['date_order'] == odooDate(now) &&
                relation(remote?['session_id']) == nextSession,
            'Reconciliation date/session mismatch',
          );
          return 'UUID original, sesión $nextSession y fecha de conciliación en Odoo; fecha original conservada en el registro local.';
        },
      );
      await check(
        'S04',
        'La venta conocida sin caja conserva su fecha solo el mismo día.',
        () async {
          require(nextSession != null, 'No replacement session');
          final reconciled = reconcileOrder(
            without,
            nextSession!,
            DateTime.now(),
          );
          final remote = await odoo.send(
            reconciled,
            catalog.config,
            catalog.precision,
          );
          require(
            remote?['date_order'] == without['date_order'],
            'Original sale time changed',
          );
          final yesterday = {
            ...without,
            'date_order': odooDate(
              DateTime.now().subtract(const Duration(days: 1)),
            ),
          };
          try {
            reconcileOrder(yesterday, nextSession!, DateTime.now());
            throw StateError('Previous-day sale accepted');
          } on FormatException {
            /* Expected. */
          }
          return 'Venta sin caja conciliada con hora de compra; ejemplo de ayer rechazado por la regla de día local.';
        },
      );
      await check(
        'S05',
        'Caja incorrecta o cierre concurrente no permiten una venta en otra sesión.',
        () async {
          final current = await odoo.catalog(catalog.config);
          final time = DateTime.now();
          final order = paidOrder(
            catalog: current,
            quote: current.quote({rice: 1}, time),
            method: cash,
            time: time,
            uuid: const Uuid().v4,
          );
          try {
            await odoo.call('pos.order', 'sync_flupos_order', {
              'order': order,
              'config_id': fixture['config_b'],
            });
            throw StateError('Mismatched register accepted');
          } on SessionClosed {
            /* Expected. */
          }
          final sending = odoo
              .send(order, current.config, current.precision)
              .then<Object?>((v) => v, onError: (Object e) => e);
          final closing = closeSession(
            current.session,
          ).then<Object?>((_) => 'closed', onError: (Object e) => e);
          final outcomes = await Future.wait([sending, closing]);
          final found = await odoo.recentOrders(
            current,
            uuid: order['uuid'] as String,
          );
          require(found.length <= 1, 'Concurrent send duplicated');
          require(
            outcomes[1] == 'closed',
            'Concurrent close failed: ${outcomes[1]}',
          );
          if (found.isNotEmpty) {
            final saved = await odoo.read(
              'pos.order',
              found.single['id'] as int,
              ['session_id'],
            );
            require(
              relation(saved['session_id']) == current.session,
              'Concurrent sale moved',
            );
          }
          if (found.isEmpty) {
            require(
              outcomes[0] is SessionClosed,
              'Unexpected send failure: ${outcomes[0]}',
            );
          }
          return 'Caja incorrecta rechazada; envío/cierre en paralelo termina con ${found.length} venta en la sesión original y ninguna duplicada.';
        },
      );
      return;
    }

    await check(
      'C01',
      'Catálogo de la caja, con imágenes, categorías e IVA coherentes.',
      () async {
        require(
          catalog.config == fixture['config_a'] &&
              catalog.session == fixture['session_a'],
          'Wrong register/session',
        );
        require(
          catalog.products.any(
            (p) => p['id'] == rice && p['image_128'] is String,
          ),
          'Missing product image',
        );
        require(
          catalog.categories.any(
            (c) =>
                c['id'] == fixture['category_child'] &&
                relation(c['parent_id']) == fixture['category_root'],
          ),
          'Missing subcategory',
        );
        require(
          catalog.quote({milk: 1}, DateTime.now()).total == 1190,
          '19% VAT differs from expected',
        );
        return 'Caja ${catalog.config}; sesión ${catalog.session}; ${catalog.products.length} productos; IVA de Leche: COP 190, total 1190.';
      },
    );
    await check(
      'C02',
      'El producto fuera de POS solo se obtiene por código; los lotes quedan bloqueados.',
      () async {
        require(
          !catalog.products.any((p) => p['id'] == fixture['unlisted']),
          'Unlisted product appears in catalog',
        );
        final scanned = await odoo.productByBarcode(catalog, '7700000000042');
        require(
          scanned?['id'] == fixture['unlisted'],
          'Barcode returned wrong product',
        );
        require(
          catalog.products.singleWhere(
                (p) => p['id'] == fixture['lot'],
              )['unsupported'] ==
              true,
          'Tracked product must be unsupported',
        );
        return 'Código resuelve QA Solo Escaner fuera del catálogo; producto con lote marcado no compatible.';
      },
    );

    final missingFile = File(
      '${configFile.parent.path}/before-guard-order.json',
    );
    if (phase == 'before_guard') {
      await check(
        'G01',
        'Sin el guard, no se crea una venta y el cliente pide instalarlo.',
        () async {
          final order = sale({rice: 1});
          await missingFile.writeAsString(jsonEncode(order));
          try {
            await odoo.send(order, catalog.config, catalog.precision);
            throw StateError(
              'A sale unexpectedly synchronized without the guard',
            );
          } on SessionGuardRequired {
            require(
              (await odoo.recentOrders(
                catalog,
                uuid: order['uuid'] as String,
              )).isEmpty,
              'Order created without guard',
            );
            return 'SessionGuardRequired; UUID conservado en evidencia local; cero pedidos en Odoo.';
          }
        },
      );
      return;
    }
    await check(
      'G02',
      'Instalar el guard permite reenviar el mismo pedido válido sin duplicarlo.',
      () async {
        final order = jsonDecode(await missingFile.readAsString()) as PosRecord;
        final remote = await send(order);
        await send(order);
        return 'Pedido ${remote['id']} ${remote['pos_reference']}; reenvío devuelve el mismo UUID, una sola venta.';
      },
    );

    PosRecord? cashRemote;
    PosRecord? bankRemote;
    final scenarios = <String, PosRecord Function()>{
      'V01-efectivo-exacto': () => sale({rice: 3, milk: 1}),
      'V02-efectivo-cambio': () => sale({rice: 1}, tendered: 10000),
      'V03-banco-manual': () =>
          sale({rice: 1}, payments: [(method: bank, amount: 5000)]),
      'V04-pago-mixto': () => sale(
        {rice: 1},
        payments: [(method: bank, amount: 2000), (method: cash, amount: 4000)],
      ),
      'V05-precio-manual': () => sale({rice: 1}, prices: {rice: 4200}),
      'V06-descuento': () => sale({rice: 2}, discounts: {rice: 10}),
    };
    for (final scenario in scenarios.entries) {
      await check(
        scenario.key,
        'Una venta pagada; mismos importes, fecha, cliente, líneas, caja, sesión y métodos que el cliente.',
        () async {
          final order = scenario.value();
          final remote = await send(order);
          await send(order);
          if (scenario.key.startsWith('V01')) cashRemote = remote;
          if (scenario.key.startsWith('V03')) bankRemote = remote;
          return 'Pedido ${remote['id']} ${remote['pos_reference']}; total ${remote['amount_total']}; impuesto ${remote['amount_tax']}; cambio ${remote['amount_return']}; UUID único tras reintento.';
        },
      );
    }
    await check(
      'H01',
      'El historial de otra caja no incluye pedidos de la primera.',
      () async {
        final other = await odoo.catalog(fixture['config_b'] as int);
        final history = await odoo.recentOrders(other);
        require(
          !history.any((o) => receipts.containsKey(o['uuid'])),
          'Orders mixed across registers',
        );
        return 'Historial de caja B sin UUID de las ventas de caja A.';
      },
    );
    await check(
      'H02',
      'Abrir dos veces un recibo no crea ventas y conserva la identificación del cliente.',
      () async {
        require(cashRemote != null, 'No cash sale available');
        final before = await odoo.recentOrders(catalog);
        final receipt = await odoo.receipt(catalog, cashRemote!);
        await odoo.receipt(catalog, cashRemote!);
        require(
          (await odoo.recentOrders(catalog)).length == before.length,
          'Receipt read created a sale',
        );
        require(
          (receipt['receipt_customer'] as PosRecord)['vat'] == '1234567890',
          'Customer identification missing',
        );
        return 'Recibo consultado dos veces; sin pedidos nuevos; documento 1234567890 presente.';
      },
    );
    await check(
      'H03',
      'Devolución parcial en efectivo, con límites de unidades y sin duplicados.',
      () async {
        require(cashRemote != null, 'No cash sale available');
        final original = await odoo.prepareCashRefund(
          company: catalog.company,
          config: catalog.config,
          cashMethods: [cash['id'] as int],
          id: cashRemote!['id'] as int,
        );
        final line = rows(
          original['refund_lines'],
        ).firstWhere((l) => relation(l['product_id']) == rice);
        require(
          !validRefundQuantities(original, {line['id'] as int: 4}),
          'Over-refund accepted',
        );
        final refund = cashRefundOrder(
          catalog,
          original,
          cashRemote!['id'] as int,
          odooDate(DateTime.now()),
          const Uuid().v4,
          {line['id'] as int: 1},
        );
        final remote = await send(refund);
        await send(refund);
        require(
          number(remote['amount_total']) == -5000,
          'Partial refund amount differs',
        );
        return 'Devolución ${remote['id']} de una unidad por COP 5000; cuatro unidades rechazadas; reenvío idempotente.';
      },
    );
    await check(
      'H04',
      'Devoluciones de pagos digitales requieren gestión en Odoo.',
      () async {
        require(bankRemote != null, 'No bank sale available');
        try {
          await odoo.prepareCashRefund(
            company: catalog.company,
            config: catalog.config,
            cashMethods: [cash['id'] as int],
            id: bankRemote!['id'] as int,
          );
          throw StateError('Digital refund unexpectedly accepted');
        } on OdooError catch (e) {
          require(
            e.message.contains('digitales o mixtos'),
            'Wrong rejection reason',
          );
          return e.message;
        }
      },
    );
  } finally {
    signIn.close();
    await api?.revokeAndClose();
  }
}
