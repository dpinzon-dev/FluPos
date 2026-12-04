import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/saved_sale_order.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final rejected in [false, true]) {
    test(
      'restaura datos en paralelo y espera acceso (rechazado=$rejected)',
      () async {
        final previousHttp = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousHttp);
        databaseFactory = databaseFactorySqflitePlugin;
        addTearDown(() => databaseFactory = null);
        final requested = Completer<void>();
        final authorize = Completer<void>();
        addTearDown(() {
          if (!authorize.isCompleted) authorize.complete();
        });
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          await request.drain<void>();
          request.response.headers.contentType = ContentType.json;
          if (request.uri.path.endsWith('/context_get')) {
            if (!requested.isCompleted) requested.complete();
            await authorize.future;
            request.response.statusCode = rejected ? 401 : 200;
            request.response.write(
              jsonEncode(
                rejected ? {'message': 'Invalid API key'} : {'uid': 17},
              ),
            );
          } else {
            request.response.statusCode = 503;
            request.response.write('{"message":"Test: sync unavailable"}');
          }
          await request.response.close();
        });
        final profile = {
          'url': 'http://127.0.0.1:${server.port}',
          'db': 'caja',
          'uid': 17,
        };
        final bytes = utf8.encode(
          jsonEncode({
            'config': 7,
            'company': 1,
            'session': 51,
            'products': [
              {'id': 10, 'image_128': 'A' * (300 * 1024)},
            ],
          }),
        );
        final chunks = [
          for (
            var offset = 0;
            offset < bytes.length;
            offset += catalogChunkBytes
          )
            {
              'part': offset ~/ catalogChunkBytes,
              'payload': Uint8List.fromList(
                bytes.sublist(
                  offset,
                  (offset + catalogChunkBytes).clamp(0, bytes.length),
                ),
              ),
            },
        ];
        const db = MethodChannel('com.tekartik.sqflite');
        const storage = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(db, (call) async {
          switch (call.method) {
            case 'getDatabasesPath':
              return 'D:/flupos-startup-access-$rejected';
            case 'openDatabase':
              return {'id': 1};
            case 'query':
              final sql = call.arguments['sql'] as String;
              if (sql == 'PRAGMA user_version') {
                return [
                  {'user_version': 15},
                ];
              }
              if (sql.contains('FROM register')) {
                return [
                  {
                    'id': 1,
                    'profile': jsonEncode(profile),
                    'catalog': jsonEncode({
                      'storage': 'catalog-chunks-v1',
                      'bytes': bytes.length,
                      'revision': 'test',
                    }),
                  },
                ];
              }
              if (sql.contains('FROM catalog_chunks')) return chunks;
              if (sql.contains('FROM active_orders')) {
                return [
                  {
                    'payload': jsonEncode({
                      'active': 1,
                      'orders': [
                        {
                          'id': 1,
                          'items': {'10': 2},
                        },
                      ],
                    }),
                  },
                ];
              }
              if (sql.contains('FROM outbox')) {
                return [
                  {
                    'uuid': 'old',
                    'ticket_sequence': 42,
                    'date': '2026-11-27 12:00:00',
                    'config': 7,
                    'remote': 'POS/1',
                    'blocked': 0,
                    'payload': '{"receipt_local_code":"LOCAL-1","lines":[]}',
                  },
                ];
              }
              return <Map<String, Object?>>[];
            default:
              throw StateError('Unexpected database call: ${call.method}');
          }
        });
        var savedLoginReads = 0;
        messenger.setMockMethodCallHandler(storage, (call) async {
          if (call.method == 'delete') return null;
          expect(call.method, 'read');
          final key = call.arguments['key'] as String;
          if (key.startsWith('odoo_login:')) {
            savedLoginReads++;
            return null;
          }
          return 'test-api-key';
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(db, null);
          messenger.setMockMethodCallHandler(storage, null);
        });
        final localReady = Completer<void>();
        final restored = <String>{};
        final register = Register(
          onStartupStage: (stage, _) {
            restored.add(stage);
            if (restored.containsAll(['history', 'active_orders']) &&
                !localReady.isCompleted) {
              localReady.complete();
            }
          },
        );
        addTearDown(register.dispose);
        var opened = false;
        final opening = register.open().then((_) => opened = true);
        await requested.future.timeout(const Duration(seconds: 5));
        await localReady.future.timeout(const Duration(seconds: 5));
        expect(
          opened,
          isFalse,
          reason:
              'Debe esperar la validación aunque los datos locales estén listos.',
        );
        expect(register.cart, {10: 2});
        expect(register.catalog!.products.single['id'], 10);
        expect(
          register.history,
          isEmpty,
          reason: 'Los tickets sincronizados no se cargan al abrir.',
        );
        expect(
          savedLoginReads,
          0,
          reason:
              'Una clave existente no requiere leer la contraseña al arrancar.',
        );
        authorize.complete();
        await opening;
        expect(register.requiresSignIn, rejected);
        expect(register.canSell, !rejected);
        expect(register.cart, {10: 2});
        final page = await register.ticketPage(query: 'LOCAL-1');
        expect(page.rows.single['order'], isA<SavedSaleOrder>());
        expect(page.rows.single['order']['receipt_local_code'], 'LOCAL-1');
        await register.sync();
      },
    );
  }
}
