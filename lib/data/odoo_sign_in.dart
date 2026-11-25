import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';

class OdooLoginRejected extends OdooError {
  const OdooLoginRejected([
    super.message =
        'Odoo rechazó el inicio de sesión. Revisa la base y tus credenciales.',
  ]);
}

String serverUrl(String input) {
  final url = input.trim().replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(
      'Introduce una dirección con http:// o https://.',
    );
  }
  return url;
}

class OdooSignIn {
  OdooSignIn(String address) : url = serverUrl(address);

  final String url;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Cookie? _session;

  Future<dynamic> _rpc(String path, PosRecord params) async {
    final request = await _http.postUrl(Uri.parse('$url$path'));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    final session = _session;
    if (session != null) request.cookies.add(session);
    final payload = utf8.encode(
      jsonEncode({'jsonrpc': '2.0', 'params': params}),
    );
    request.contentLength = payload.length;
    request.add(payload);
    final response = await request.close().timeout(const Duration(seconds: 12));
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      if (path == '/web/session/authenticate' && response.statusCode == 401) {
        throw const OdooLoginRejected();
      }
      throw OdooError(
        'Odoo respondió HTTP ${response.statusCode}.',
        response.statusCode,
      );
    }
    for (final cookie in response.cookies) {
      if (cookie.name == 'session_id') _session = cookie;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const OdooError(
        'La dirección no devolvió una respuesta válida de Odoo.',
      );
    }
    if (decoded is! PosRecord) {
      throw const OdooError('Odoo rechazó la solicitud.');
    }
    if (decoded['error'] case final Map error) {
      final data = error['data'];
      final name = data is Map ? data['name'] : null;
      if (path == '/web/session/authenticate' &&
          name == 'odoo.exceptions.AccessDenied') {
        throw const OdooLoginRejected();
      }
      final status = name == 'odoo.exceptions.AccessError'
          ? 403
          : name == 'odoo.exceptions.AccessDenied'
          ? 401
          : [
              'odoo.exceptions.UserError',
              'odoo.exceptions.ValidationError',
            ].contains(name)
          ? 400
          : 500;
      throw OdooError('Odoo rechazó la solicitud.', status);
    }
    if (!decoded.containsKey('result')) {
      throw const OdooError('Odoo rechazó la solicitud.');
    }
    return decoded['result'];
  }

  Future<List<String>> databases() async {
    final result = await _rpc('/web/database/list', {});
    if (result is! List) return [];
    return result.whereType<String>().toSet().toList()..sort();
  }

  Future<dynamic> _model(
    String model,
    String method,
    List<Object> args, [
    PosRecord kwargs = const {},
  ]) => _rpc('/web/dataset/call_kw/$model/$method', {
    'model': model,
    'method': method,
    'args': args,
    'kwargs': kwargs,
  });

  Future<String> _keyDuration(String wizard) async {
    final Object? fields;
    try {
      fields = await _model(
        wizard,
        'fields_get',
        [
          ['duration'],
        ],
        {
          'attributes': ['selection'],
        },
      );
    } on OdooError {
      // Keep sign-in working on servers that restrict field metadata.
      return '1';
    }
    final duration = fields is Map ? fields['duration'] : null;
    return preferredKeyDuration(duration is Map ? duration['selection'] : null);
  }

  Future<Odoo> login(
    String database,
    String username,
    String password, {
    int? expectedUser,
  }) async {
    final session = await _rpc('/web/session/authenticate', {
      'db': database,
      'login': username,
      'password': password,
    });
    if (session is! PosRecord || session['uid'] is! int || _session == null) {
      throw const OdooLoginRejected(
        'Odoo no completó el inicio de sesión con contraseña.',
      );
    }
    if (expectedUser != null && session['uid'] != expectedUser) {
      throw const OdooLoginRejected(
        'Inicia sesión con el usuario de la caja guardada.',
      );
    }
    try {
      const wizard = 'res.users.apikeys.description';
      final duration = await _keyDuration(wizard);
      final id =
          await _model(wizard, 'create', [
                {'name': 'FluPos Android', 'duration': duration},
              ])
              as int;
      var action =
          await _model(wizard, 'make_key', [
                [id],
              ])
              as PosRecord;
      if (action['res_model'] == 'res.users.identitycheck') {
        action =
            await _model(
                  'res.users.identitycheck',
                  'run_check',
                  [
                    [action['res_id'] as int],
                  ],
                  {
                    'context': {'password': password},
                  },
                )
                as PosRecord;
      }
      final context = action['context'];
      final key = context is PosRecord ? context['default_key'] : null;
      if (key is String && key.isNotEmpty) return Odoo(url, database, key);
    } on TypeError {
      throw const OdooError(
        'Odoo devolvió una respuesta de conexión inválida.',
      );
    } on OdooError catch (error) {
      if (error.status == null ||
          error.status! >= 500 ||
          error.status == 429 ||
          error.status == 408) {
        rethrow;
      }
      // The browser session has authenticated, but key creation was denied.
    }
    throw const OdooLoginRejected(
      'Odoo no permitió crear la clave de conexión. Revisa los permisos de tu cuenta.',
    );
  }

  void close() => _http.close(force: true);
}

String preferredKeyDuration(Object? selection) {
  var longest = 0;
  if (selection is List) {
    for (final option in selection) {
      if (option is! List || option.isEmpty || option.first is! String) {
        continue;
      }
      final days = int.tryParse(option.first as String);
      if (days == 0) return '0';
      if (days != null && days > longest) longest = days;
    }
  }
  // The standard wizard always offers one day to internal users.
  return longest > 0 ? longest.toString() : '1';
}
