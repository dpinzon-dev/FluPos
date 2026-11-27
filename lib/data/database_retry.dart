import 'package:sqflite/sqflite.dart';

/// Only for reads, opening a database, or a fully rolled-back local transaction.
/// Never wrap a server request or a partially committed sale in this retry.
Future<T> retryDatabaseBusy<T>(Future<T> Function() operation) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await operation();
    } on DatabaseException catch (error) {
      final code = error.getResultCode();
      final primary = code == null ? null : code & 0xff;
      final message = error.toString().toLowerCase();
      final locked =
          primary == 5 ||
          primary == 6 ||
          (code == null &&
              (message.contains('database is locked') ||
                  message.contains('database table is locked')));
      if (!locked || attempt >= 9) rethrow;
      // Yield the plugin's worker thread so the other connection can finish.
      await Future<void>.delayed(
        Duration(milliseconds: (100 * (1 << attempt)).clamp(100, 1000)),
      );
    }
  }
}
