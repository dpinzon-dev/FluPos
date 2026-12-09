import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:sqflite/sqflite.dart';

import 'support/native_sqlite.dart';

// Exercise the real Register and sqflite transaction wrapper against file-backed
// SQLite. Only the Android method-channel transport and server are replaced.
class _OfflineRegister extends Register {
  @override
  Future<void> sync({
    bool refresh = false,
    bool retry = false,
    String? preferredUuid,
    PosRecord? catalogEvent,
  }) async {}
}

class _Storage {
  _Storage(this.directory)
    : db = NativeSqlite(databasePath: '${directory.path}/checkout.db');

  final Directory directory;
  NativeSqlite db;
  int busyDrafts = 0;
  int busyCommits = 0;
  int draftWrites = 0;
  bool failDraft = false;
  String? failTransaction;
  Completer<void>? draftGate;
  final writtenUuids = <String>[];

  void fail({bool busy = false}) => throw PlatformException(
    code: 'sqlite_error',
    message: busy
        ? 'database is locked (code 5 SQLITE_BUSY)'
        : 'database or disk is full (code 13 SQLITE_FULL)',
  );

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'getDatabasesPath') return directory.path;
    if (call.method == 'openDatabase') return {'id': 1};
    if (call.method == 'closeDatabase') return null;
    final args = call.arguments as Map;
    final sql = args['sql'] as String;
    final values = (args['arguments'] as List?)?.cast<Object?>();
    switch (call.method) {
      case 'query':
        return db.rawQuery(sql, values);
      case 'insert':
        if (sql.contains('active_orders') && args['transactionId'] == null) {
          draftWrites++;
          final gate = draftGate;
          draftGate = null;
          if (gate != null) await gate.future;
          if (busyDrafts > 0) {
            busyDrafts--;
            fail(busy: true);
          }
          if (failDraft) fail();
        }
        if (sql.contains('outbox')) {
          // Obtain the UUID by column name, independent of INSERT column order.
          final columns = RegExp(r'\(([^)]+)\) VALUES')
              .firstMatch(sql)!
              .group(1)!
              .split(',')
              .map((column) => column.trim())
              .toList();
          writtenUuids.add(values![columns.indexOf('uuid')] as String);
        }
        if (args['transactionId'] != null &&
            ((failTransaction == 'ticket' && sql.contains('outbox')) ||
                (failTransaction == 'replacement' &&
                    sql.contains('active_orders')))) {
          failTransaction = null;
          fail();
        }
        return db.rawInsert(sql, values);
      case 'update':
        await db.execute(sql, values);
        return 1;
      case 'execute':
        if (sql == 'COMMIT' && busyCommits > 0) {
          busyCommits--;
          fail(busy: true);
        }
        if (sql == 'COMMIT' && failTransaction == 'commit') {
          failTransaction = null;
          fail();
        }
        await db.execute(sql, values);
        return args['inTransaction'] == true ? {'transactionId': 1} : null;
      default:
        throw StateError('Unexpected database operation: ${call.method}');
    }
  }

  void reopenFile() {
    db.close();
    db = NativeSqlite(databasePath: '${directory.path}/checkout.db');
  }
}

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('Expected operation did not complete');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<PosRecord?> _pay(Register register, {Catalog? snapshot}) {
  final catalog = snapshot ?? register.catalog!;
  final quote = register.quote(catalog, DateTime.now());
  return register.checkout(catalog, quote, catalog.methods.first, null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const database = MethodChannel('com.tekartik.sqflite');
  const credentials = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Storage storage;
  late _OfflineRegister register;
  final registers = <Register>[];

  setUp(() async {
    databaseFactory = databaseFactorySqflitePlugin;
    storage = _Storage(
      await Directory.systemTemp.createTemp('flupos-checkout-'),
    );
    messenger.setMockMethodCallHandler(database, storage.handle);
    messenger.setMockMethodCallHandler(credentials, (_) async => null);
    register = _OfflineRegister();
    registers.add(register);
    await register.open();
    register.profile = {'uid': 7, 'db': 'test', 'url': 'https://offline.test'};
    register.catalog = Catalog({
      'config': 1,
      'session': 2,
      'company': 1,
      'currency': 'COP',
      'decimals': 0,
      'precision': 1,
      'can_set_price': true,
      'rules': [],
      'products': [
        {'id': 10, 'display_name': 'Leche', 'lst_price': 1000},
        {'id': 11, 'display_name': 'Sin registro', 'lst_price': 0},
      ],
      'methods': [
        {'id': 1, 'name': 'Efectivo', 'type': 'cash'},
      ],
    });
    await storage.db.insert('register', {
      'id': 1,
      'profile': jsonEncode(register.profile),
      'catalog': jsonEncode(register.catalog!.data),
    });
    await register.saveSettings(quickProduct: register.catalog!.products.last);
  });

  tearDown(() async {
    for (final register in registers) {
      register.dispose();
    }
    registers.clear();
    await (await openRegisterDatabase()).close();
    messenger.setMockMethodCallHandler(database, null);
    messenger.setMockMethodCallHandler(credentials, null);
    databaseFactory = null;
    storage.db.close();
    await storage.directory.delete(recursive: true);
  });

  Future<Register> reopen() async {
    storage.reopenFile();
    final restored = _OfflineRegister();
    registers.add(restored);
    await restored.open();
    return restored;
  }

  test(
    'guarda todos los cambios antes de validar y recupera el carrito si falla',
    () async {
      final gate = Completer<void>();
      storage.draftGate = gate;
      register.quantity(10, 1);
      await _until(() => storage.draftWrites == 1);
      register.quantity(10, 1);
      register.addQuickItem(const QuickSaleLine(11, 500, 3));
      final expected = jsonDecode(jsonEncode(register.activeOrder.toJson()));
      final invalid = Catalog({...register.catalog!.data, 'session': 999});
      final checkout = _pay(register, snapshot: invalid);
      final failure = expectLater(checkout, throwsA(isA<SessionClosed>()));
      expect(register.saving, isTrue);
      expect(register.checkoutStage, 'Guardando carrito…');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(storage.draftWrites, 1, reason: 'Los guardados esperan su turno.');
      gate.complete();
      await failure;
      expect(register.saving, isFalse);
      expect(register.checkoutStage, isNull);
      expect(await storage.db.query('outbox'), isEmpty);
      final restored = await reopen();
      expect(restored.activeOrder.toJson(), expected);
    },
  );

  for (final stage in ['ticket', 'replacement', 'commit']) {
    test(
      'un fallo en $stage conserva el carrito al reabrir, sin venta parcial',
      () async {
        register.quantity(10, 2);
        register.addQuickItem(const QuickSaleLine(11, 500, 3));
        storage.failTransaction = stage;
        await expectLater(_pay(register), throwsA(isA<DatabaseException>()));
        expect(register.cart, {10: 2});
        expect(register.quickItems.single.quantity, 3);
        expect(register.saving, isFalse);
        expect(await storage.db.query('outbox'), isEmpty);
        final restored = await reopen();
        expect(restored.cart, {10: 2});
        expect(restored.quickItems.single.quantity, 3);
      },
    );
  }

  test(
    'reintenta bloqueos del carrito y del commit sin duplicar la venta',
    () async {
      storage.busyDrafts = 1;
      storage.busyCommits = 1;
      register.quantity(10, 2);
      final stages = <String?>[];
      register.addListener(() => stages.add(register.checkoutStage));
      final order = (await _pay(register))!;
      expect(
        stages,
        containsAll([
          'Guardando carrito…',
          'Comprobando venta…',
          'Guardando venta…',
          null,
        ]),
      );
      expect(storage.writtenUuids, hasLength(2));
      expect(storage.writtenUuids.toSet(), {order['uuid']});
      final stored = await storage.db.query('outbox');
      expect(stored, hasLength(1));
      expect(
        jsonDecode(stored.single['payload'] as String)['receipt_local_code'],
        isNotEmpty,
      );
      expect(register.cart, isEmpty);
      final restored = await reopen();
      expect(restored.cart, isEmpty);
      expect(restored.history.single['uuid'], order['uuid']);
    },
  );

  test(
    'un guardado fallido no bloquea reintentos ni borra otras órdenes',
    () async {
      storage.failDraft = true;
      register.quantity(10, 2);
      await _until(() => register.status != null);
      await expectLater(_pay(register), throwsA(isA<OdooError>()));
      expect(register.cart, {10: 2});
      expect(await storage.db.query('outbox'), isEmpty);
      storage.failDraft = false;
      register.newOrder();
      register.quantity(10, 3);
      register.switchOrder(1);
      final order = (await _pay(register))!;
      final restored = await reopen();
      expect(restored.activeOrder.isEmpty, isTrue);
      expect(restored.activeOrders.first.items, {10: 3});
      expect(restored.history.single['uuid'], order['uuid']);
    },
  );

  test('pulsar de nuevo mientras guarda no produce dos ventas', () async {
    final gate = Completer<void>();
    storage.draftGate = gate;
    register.quantity(10, 1);
    await _until(() => storage.draftWrites == 1);
    final checkout = _pay(register);
    expect(await _pay(register), isNull);
    gate.complete();
    final order = await checkout;
    expect(order, isNotNull);
    expect(await storage.db.query('outbox'), hasLength(1));
  });
}
