import 'dart:convert';

import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const backgroundRegisterChannel = MethodChannel('flupos/background_register');

Future<Catalog?> fetchOpenRegister(Odoo odoo, Catalog cached) async {
  final session = await odoo.currentSession(cached.config);
  if (session == null ||
      (session == cached.session && cached.data['session_closed'] != true) ||
      await odoo.sessionState(session, cached.config, cached.company) !=
          'opened') {
    return null;
  }
  final fresh = await odoo.catalog(cached.config);
  if (fresh.session != session ||
      fresh.data['session_closed'] == true ||
      fresh.company != cached.company ||
      fresh.currency != cached.currency ||
      fresh.precision != cached.precision) {
    return null;
  }
  return fresh;
}

Future<void> refreshBackgroundRegister() async {
  // Use a separate handle from the foreground Flutter engine.
  final db = await openRegisterDatabase(singleInstance: false);
  Odoo? odoo;
  try {
    final saved = (await db.query('register')).singleOrNull;
    if (saved == null) return;
    final key = await const FlutterSecureStorage().read(key: 'odoo_key');
    if (key == null) return;
    final latest = (await db.query(
      'register',
      columns: ['profile'],
    )).singleOrNull;
    if (latest?['profile'] != saved['profile']) return;
    final profile = jsonDecode(saved['profile'] as String) as PosRecord;
    final cached = Catalog(jsonDecode(saved['catalog'] as String) as PosRecord);
    odoo = Odoo(profile['url'] as String, profile['db'] as String, key);
    final fresh = await fetchOpenRegister(odoo, cached);
    if (fresh == null) return;

    // A foreground update, a switch of register, or logout wins over this job.
    await db.update(
      'register',
      {'catalog': jsonEncode(fresh.data)},
      where: 'id = ? AND profile = ? AND catalog = ?',
      whereArgs: [saved['id'], saved['profile'], saved['catalog']],
    );
  } finally {
    odoo?.close();
    await db.close();
  }
}
