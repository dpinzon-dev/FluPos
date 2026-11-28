import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:sqflite/sqflite.dart';

/// Native SQLite, with an Android-sized row limit for recovery tests.
class NativeSqlite implements DatabaseExecutor {
  NativeSqlite({String databasePath = ':memory:'}) {
    final path = databasePath.toNativeUtf8();
    final output = calloc<Pointer<Void>>();
    try {
      if (_open(path, output) != 0) throw StateError('SQLite open failed');
      _db = output.value;
    } finally {
      malloc.free(path);
      calloc.free(output);
    }
  }
  static final _lib = DynamicLibrary.open(
    Platform.isWindows
        ? 'winsqlite3.dll'
        : Platform.isMacOS
        ? '/usr/lib/libsqlite3.dylib'
        : 'libsqlite3.so.0',
  );
  static final _open = _lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>),
        int Function(Pointer<Utf8>, Pointer<Pointer<Void>>)
      >('sqlite3_open');
  static final _close = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_close');
  static final _prepare = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int32,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Utf8>>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Utf8>>,
        )
      >('sqlite3_prepare_v2');
  static final _step = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_step');
  static final _finalize = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_finalize');
  static final _bindNull = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('sqlite3_bind_null');
  static final _bindInt = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Int64),
        int Function(Pointer<Void>, int, int)
      >('sqlite3_bind_int64');
  static final _bindDouble = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Double),
        int Function(Pointer<Void>, int, double)
      >('sqlite3_bind_double');
  static final _bindText = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Int32,
          Pointer<Utf8>,
          Int32,
          Pointer<Void>,
        ),
        int Function(Pointer<Void>, int, Pointer<Utf8>, int, Pointer<Void>)
      >('sqlite3_bind_text');
  static final _bindBlob = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Int32,
          Pointer<Uint8>,
          Int32,
          Pointer<Void>,
        ),
        int Function(Pointer<Void>, int, Pointer<Uint8>, int, Pointer<Void>)
      >('sqlite3_bind_blob');
  static final _columns = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_column_count');
  static final _columnName = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Int32),
        Pointer<Utf8> Function(Pointer<Void>, int)
      >('sqlite3_column_name');
  static final _columnType = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('sqlite3_column_type');
  static final _columnInt = _lib
      .lookupFunction<
        Int64 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('sqlite3_column_int64');
  static final _columnDouble = _lib
      .lookupFunction<
        Double Function(Pointer<Void>, Int32),
        double Function(Pointer<Void>, int)
      >('sqlite3_column_double');
  static final _columnText = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Int32),
        Pointer<Utf8> Function(Pointer<Void>, int)
      >('sqlite3_column_text');
  static final _columnBlob = _lib
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Void>, Int32),
        Pointer<Uint8> Function(Pointer<Void>, int)
      >('sqlite3_column_blob');
  static final _columnBytes = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('sqlite3_column_bytes');
  static final _changes = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_changes');
  static final _lastId = _lib
      .lookupFunction<
        Int64 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('sqlite3_last_insert_rowid');
  static final _error = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('sqlite3_errmsg');
  late Pointer<Void> _db;
  int largestRow = 0;
  int? failChunkAfter;
  int? failImageAfter;
  int _imageWrites = 0;
  int _chunkWrites = 0;
  void close() => _close(_db);

  List<Map<String, Object?>> _run(String sql, List<Object?>? arguments) {
    if (sql.startsWith('INSERT INTO catalog_image_chunks') &&
        failImageAfter != null &&
        _imageWrites++ >= failImageAfter!) {
      throw StateError('Simulated interrupted image write');
    }
    if (sql.startsWith('INSERT INTO catalog_chunks') &&
        failChunkAfter != null &&
        _chunkWrites++ >= failChunkAfter!) {
      throw StateError('Simulated interrupted catalog write');
    }
    final command = sql.toNativeUtf8();
    final output = calloc<Pointer<Void>>();
    final allocations = <Pointer<Void>>[];
    Pointer<Void> statement = nullptr;
    try {
      if (_prepare(_db, command, -1, output, nullptr) != 0) {
        throw StateError(_error(_db).toDartString());
      }
      statement = output.value;
      for (var index = 0; index < (arguments?.length ?? 0); index++) {
        final value = arguments![index];
        final int result;
        if (value == null) {
          result = _bindNull(statement, index + 1);
        } else if (value is int) {
          result = _bindInt(statement, index + 1, value);
        } else if (value is double) {
          result = _bindDouble(statement, index + 1, value);
        } else if (value is String) {
          final pointer = value.toNativeUtf8();
          allocations.add(pointer.cast());
          result = _bindText(
            statement,
            index + 1,
            pointer,
            utf8.encode(value).length,
            nullptr,
          );
        } else if (value is List<int>) {
          final pointer = malloc<Uint8>(value.length);
          pointer.asTypedList(value.length).setAll(0, value);
          allocations.add(pointer.cast());
          result = _bindBlob(
            statement,
            index + 1,
            pointer,
            value.length,
            nullptr,
          );
        } else {
          throw StateError('Unsupported SQLite parameter');
        }
        if (result != 0) throw StateError(_error(_db).toDartString());
      }
      final rows = <Map<String, Object?>>[];
      while (true) {
        final status = _step(statement);
        if (status == 101) break;
        if (status != 100) throw StateError(_error(_db).toDartString());
        final row = <String, Object?>{};
        var size = 0;
        for (var index = 0; index < _columns(statement); index++) {
          final length = _columnBytes(statement, index);
          size += length;
          row[_columnName(
            statement,
            index,
          ).toDartString()] = switch (_columnType(statement, index)) {
            1 => _columnInt(statement, index),
            2 => _columnDouble(statement, index),
            3 => _columnText(statement, index).toDartString(length: length),
            4 => Uint8List.fromList(
              _columnBlob(statement, index).asTypedList(length),
            ),
            _ => null,
          };
        }
        if (size > 2 * 1024 * 1024) {
          throw StateError('Row too big to fit into CursorWindow');
        }
        if (size > largestRow) largestRow = size;
        rows.add(row);
      }
      return rows;
    } finally {
      if (statement != nullptr) _finalize(statement);
      for (final pointer in allocations) {
        malloc.free(pointer);
      }
      malloc.free(command);
      calloc.free(output);
    }
  }

  Future<T> transaction<T>(Future<T> Function(NativeSqlite) action) async {
    await execute('BEGIN');
    try {
      final result = await action(this);
      await execute('COMMIT');
      return result;
    } catch (_) {
      await execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    _run(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async => _run(sql, arguments);
  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    _run(sql, arguments);
    return _lastId(_db);
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => rawQuery(
    'SELECT ${distinct == true ? 'DISTINCT ' : ''}${columns?.join(', ') ?? '*'} FROM $table${where == null ? '' : ' WHERE $where'}${groupBy == null ? '' : ' GROUP BY $groupBy'}${having == null ? '' : ' HAVING $having'}${orderBy == null ? '' : ' ORDER BY $orderBy'}${limit == null ? '' : ' LIMIT $limit'}${offset == null ? '' : ' OFFSET $offset'}',
    whereArgs,
  );
  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) => rawInsert(
    'INSERT ${conflictAlgorithm == ConflictAlgorithm.replace ? 'OR REPLACE ' : ''}INTO $table (${values.keys.join(', ')}) VALUES (${List.filled(values.length, '?').join(', ')})',
    values.values.toList(),
  );
  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    _run(
      'UPDATE $table SET ${values.keys.map((key) => '$key = ?').join(', ')}${where == null ? '' : ' WHERE $where'}',
      [...values.values, ...?whereArgs],
    );
    return _changes(_db);
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    _run(
      'DELETE FROM $table${where == null ? '' : ' WHERE $where'}',
      whereArgs,
    );
    return _changes(_db);
  }

  @override
  Batch batch() => _NativeBatch(this);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NativeBatch implements Batch {
  _NativeBatch(this.db);
  final NativeSqlite db;
  final operations = <Future<int> Function()>[];
  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) {
    operations.add(() => db.delete(table, where: where, whereArgs: whereArgs));
  }

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    operations.add(
      () => db.insert(table, values, conflictAlgorithm: conflictAlgorithm),
    );
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    final results = <Object?>[];
    for (final operation in operations) {
      results.add(await operation());
    }
    return noResult == true ? [] : results;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
