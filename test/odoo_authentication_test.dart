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
    odoo.onSignInRequired = () => signInRequests++;
    expect(await odoo.identity(), 17);

    responseCode = HttpStatus.forbidden;
    await expectLater(
      odoo.identity(),
      throwsA(isA<OdooError>().having((error) => error.status, 'status', 403)),
    );
    expect(signInRequests, 0);

    responseCode = HttpStatus.unauthorized;
    await expectLater(odoo.identity(), throwsA(isA<OdooSignInRequired>()));
    expect(signInRequests, 1);
  });
}
