import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/odoo_credentials.dart';
import 'package:flu_pos/domain/pos.dart';

class _Server {
  late HttpServer http;
  var password = 'test-password';
  var uid = 17;
  var unavailable = false;
  var authCalls = 0;
  var createdKeys = 0;
  var acceptedWrites = 0;
  var revokedKeys = 0;
  final authStarted = Completer<void>();
  Completer<void>? gate;
  String get url => 'http://127.0.0.1:${http.port}';
  String get key => 'renewed-$createdKeys';

  Future<void> open() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join()) as PosRecord;
      final path = request.uri.path;
      var status = 200;
      Object? result;
      if (path == '/web/session/authenticate') {
        authCalls++;
        if (!authStarted.isCompleted) authStarted.complete();
        if (gate != null) await gate!.future;
        final params = body['params'] as PosRecord;
        if (unavailable) {
          status = 503;
          result = {'message': 'Temporary outage'};
        } else if (params['db'] != 'caja' ||
            params['login'] != 'cashier' ||
            params['password'] != password) {
          result = {
            'error': {
              'code': 100,
              'data': {'name': 'odoo.exceptions.AccessDenied'},
            },
          };
        } else {
          request.response.cookies.add(Cookie('session_id', 'test-session'));
          result = {
            'result': {'uid': uid},
          };
        }
      } else if (path.startsWith('/web/dataset/')) {
        final method = (body['params'] as PosRecord)['method'];
        result = switch (method) {
          'fields_get' => {
            'duration': {
              'selection': [
                ['1', 'One day'],
              ],
            },
          },
          'create' => 1,
          'make_key' => {'res_model': 'res.users.identitycheck', 'res_id': 2},
          'run_check' => {
            'context': {'default_key': 'renewed-${++createdKeys}'},
          },
          _ => null,
        };
        result = {'result': result};
      } else if (request.headers.value('Authorization') != 'Bearer $key' ||
          request.headers.value('X-Odoo-Database') != 'caja' ||
          createdKeys == 0) {
        status = 401;
        result = {'message': 'Invalid apikey'};
      } else if (path.endsWith('/context_get')) {
        result = {'uid': uid};
      } else if (path.endsWith('/revoke')) {
        revokedKeys++;
        result = true;
      } else {
        acceptedWrites++;
        result = {'id': 91};
      }
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(result));
      await request.response.close();
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const credentials = OdooCredentials();
  late Map<String, String> secrets;
  late _Server server;
  late Odoo client;
  late PosRecord profile;
  late int signInRequests;
  HttpOverrides? previousHttp;

  setUp(() async {
    previousHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    secrets = {};
    messenger.setMockMethodCallHandler(storageChannel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      switch (call.method) {
        case 'read':
          return secrets[key];
        case 'write':
          secrets[key] = args['value'] as String;
          return null;
        case 'delete':
          secrets.remove(key);
          return null;
        default:
          throw StateError('Unexpected secure storage operation');
      }
    });
    server = _Server();
    await server.open();
    profile = {'url': server.url, 'db': 'caja', 'uid': 17};
    await credentials.save(
      profile,
      'expired',
      username: 'cashier',
      password: 'test-password',
    );
    client = Odoo(server.url, 'caja', 'expired');
    signInRequests = 0;
    client.onSignInRequired = () => signInRequests++;
    client.onRenewCredentials = () => credentials.renew(client, 17);
  });

  tearDown(() async {
    client.close();
    await server.http.close(force: true);
    messenger.setMockMethodCallHandler(storageChannel, null);
    HttpOverrides.global = previousHttp;
  });

  test(
    'renueva una sola vez y repite la escritura solo después del 401',
    () async {
      final results = await Future.wait([
        client.call('pos.order', 'sync_flupos_order', {
          'order': {'uuid': 'same-sale'},
        }),
        client.identity(),
        client.identity(),
      ]);
      expect(results.first, {'id': 91});
      expect(results.skip(1), [17, 17]);
      expect(server.authCalls, 1);
      expect(server.createdKeys, 1);
      expect(server.acceptedWrites, 1);
      expect(signInRequests, 0);
      expect(client.key, 'renewed-1');
      expect(await credentials.readKey(profile), 'renewed-1');
    },
  );

  test(
    'una contraseña cambiada exige acceso manual sin ejecutar la venta',
    () async {
      server.password = 'changed-password';
      await expectLater(
        client.call('pos.order', 'sync_flupos_order', {}),
        throwsA(isA<OdooSignInRequired>()),
      );
      expect(signInRequests, 1);
      expect(server.acceptedWrites, 0);
      expect(server.createdKeys, 0);
      expect(await credentials.hasLogin(profile), isFalse);
    },
  );

  test(
    'un fallo de servidor conserva las credenciales para volver a intentar',
    () async {
      server.unavailable = true;
      await expectLater(
        client.identity(),
        throwsA(
          isA<OdooError>().having((error) => error.status, 'status', 503),
        ),
      );
      expect(signInRequests, 0);
      expect(await credentials.hasLogin(profile), isTrue);
      server.unavailable = false;
      expect(await client.identity(), 17);
      expect(signInRequests, 0);
    },
  );

  test(
    'no reutiliza las credenciales de otra base o de otro usuario',
    () async {
      final other = Odoo(server.url, 'otra', 'expired');
      addTearDown(other.close);
      other.onRenewCredentials = () => credentials.renew(other, 17);
      await expectLater(other.identity(), throwsA(isA<OdooSignInRequired>()));
      expect(await credentials.renew(client, 18), isNull);
      expect(server.authCalls, 0);
    },
  );

  test('rechaza otra identidad aunque la contraseña sea válida', () async {
    server.uid = 18;
    await expectLater(client.identity(), throwsA(isA<OdooSignInRequired>()));
    expect(signInRequests, 1);
    expect(server.createdKeys, 0);
  });

  test(
    'cerrar sesión durante la renovación borra la contraseña y revoca la clave tardía',
    () async {
      var active = true;
      server.gate = Completer<void>();
      final renewal = credentials.renew(client, 17, isCurrent: () => active);
      await server.authStarted.future;
      active = false;
      await credentials.clear(profile);
      server.gate!.complete();
      expect(await renewal, isNull);
      expect(await credentials.hasLogin(profile), isFalse);
      expect(await credentials.readKey(profile), isNull);
      expect(server.revokedKeys, 1);
      expect(secrets, isEmpty);
    },
  );
}
