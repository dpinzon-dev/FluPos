import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/odoo_sign_in.dart';
import 'package:flu_pos/domain/pos.dart';

/// Passwords and renewed keys are encrypted and bound to one Odoo identity.
class OdooCredentials {
  const OdooCredentials();
  static const _storage = FlutterSecureStorage();

  String _slot(PosRecord profile, String kind) =>
      'odoo_$kind:${base64Url.encode(utf8.encode(jsonEncode([profile['url'], profile['db'], profile['uid']])))}';

  Future<String?> readKey(PosRecord profile) async =>
      await _storage.read(key: _slot(profile, 'key')) ??
      await _storage.read(key: 'odoo_key');

  Future<bool> hasLogin(PosRecord profile) async =>
      await _storage.read(key: _slot(profile, 'login')) != null;

  Future<void> save(
    PosRecord profile,
    String key, {
    String? username,
    String? password,
  }) async {
    // Keep the old slot for compatibility with devices upgrading this version.
    await _storage.write(key: 'odoo_key', value: key);
    await _storage.write(key: _slot(profile, 'key'), value: key);
    if (username != null && password != null) {
      await _storage.write(
        key: _slot(profile, 'login'),
        value: jsonEncode({'username': username, 'password': password}),
      );
    }
  }

  Future<void> clearKey(PosRecord profile) async {
    await _storage.delete(key: _slot(profile, 'key'));
    await _storage.delete(key: 'odoo_key');
  }

  Future<void> clear(PosRecord profile) async {
    // Remove the password first so an in-flight renewal cannot reuse it.
    await _storage.delete(key: _slot(profile, 'login'));
    await clearKey(profile);
  }

  Future<String?> renew(
    Odoo current,
    int uid, {
    bool Function()? isCurrent,
  }) async {
    final profile = <String, dynamic>{
      'url': current.url,
      'db': current.database,
      'uid': uid,
    };
    final slot = _slot(profile, 'login');
    final saved = await _storage.read(key: slot);
    if (saved == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(saved);
    } on FormatException {
      return null;
    }
    if (decoded is! PosRecord ||
        decoded['username'] is! String ||
        decoded['password'] is! String) {
      return null;
    }
    final connection = OdooSignIn(current.url);
    Odoo? renewed;
    var accepted = false;
    Future<bool> stillCurrent() async =>
        (isCurrent?.call() ?? true) && await _storage.read(key: slot) == saved;
    try {
      if (!await stillCurrent()) return null;
      renewed = await connection.login(
        current.database,
        decoded['username'] as String,
        decoded['password'] as String,
        expectedUser: uid,
      );
      if (await renewed.identity() != uid) {
        throw const OdooLoginRejected(
          'Inicia sesión con el usuario de la caja guardada.',
        );
      }
      if (!await stillCurrent()) return null;
      // Never rewrite the saved password during renewal, particularly after logout.
      await _storage.write(key: _slot(profile, 'key'), value: renewed.key);
      if (!await stillCurrent()) return null;
      accepted = true;
      return renewed.key;
    } on OdooError catch (error) {
      if (error is! OdooLoginRejected && error is! OdooSignInRequired) rethrow;
      if (await _storage.read(key: slot) == saved) {
        await _storage.delete(key: slot);
      }
      return null;
    } finally {
      connection.close();
      if (renewed != null) {
        if (accepted) {
          renewed.close();
        } else {
          await renewed.revokeAndClose();
        }
      }
    }
  }
}
