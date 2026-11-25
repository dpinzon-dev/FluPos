import 'dart:convert';
import 'dart:io';

import 'package:flu_pos/data/odoo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('solo el 401 invalida la autenticación de Odoo', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var responseCode = HttpStatus.ok;
    server.listen((request) async {
      await request.drain<void>();
      request.response
        ..statusCode = responseCode
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'uid': 17}));
      await request.response.close();
    });
    final odoo = Odoo('http://127.0.0.1:${server.port}', 'test', 'test');
    addTearDown(odoo.close);
    var signInRequests = 0;
    var renewals = 0;
    odoo.onRenewCredentials = () async {
      renewals++;
      return null;
    };
    odoo.onSignInRequired = () => signInRequests++;
    expect(await odoo.identity(), 17);

    responseCode = HttpStatus.forbidden;
    await expectLater(
      odoo.identity(),
      throwsA(isA<OdooError>().having((error) => error.status, 'status', 403)),
    );
    expect(signInRequests, 0);
    expect(renewals, 0);

    responseCode = HttpStatus.unauthorized;
    await expectLater(odoo.identity(), throwsA(isA<OdooSignInRequired>()));
    expect(signInRequests, 1);
    expect(renewals, 1);
  });

  test(
    'no entra en un bucle si Odoo también rechaza la clave renovada',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) async {
        await request.drain<void>();
        requests++;
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
      });
      final odoo = Odoo('http://127.0.0.1:${server.port}', 'test', 'expired');
      addTearDown(odoo.close);
      var renewals = 0;
      var signIns = 0;
      odoo.onRenewCredentials = () async {
        renewals++;
        return 'new-key';
      };
      odoo.onSignInRequired = () => signIns++;
      await expectLater(odoo.identity(), throwsA(isA<OdooSignInRequired>()));
      expect(requests, 2);
      expect(renewals, 1);
      expect(signIns, 1);
    },
  );
}
