import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/database_retry.dart';

class _ImageJob {
  _ImageJob(this.key, this.generation);
  final String key;
  final int generation;
  final result = Completer<Uint8List?>();
}

/// Decode only requested thumbnails. Bound cache, queued work, and concurrency.
class CatalogImageLoader {
  CatalogImageLoader(this.db);
  final DatabaseExecutor db;
  final _cache = <String, Future<Uint8List?>>{};
  final _sizes = <String, int>{};
  final _queue = <_ImageJob>[];
  var _active = 0;
  var _bytes = 0;
  var _generation = 0;

  Future<Uint8List?> load(String key) {
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final job = _ImageJob(key, _generation);
    _cache[key] = job.result.future;
    _queue.add(job);
    while (_queue.length > 32) {
      final obsolete = _queue.removeAt(0);
      _cache.remove(obsolete.key);
      obsolete.result.complete(null);
    }
    _trim();
    _pump();
    return job.result.future;
  }

  void _trim() {
    while (_cache.length > 64 || _bytes > 4 * 1024 * 1024) {
      final key = _cache.keys.first;
      _cache.remove(key);
      _bytes -= _sizes.remove(key) ?? 0;
    }
  }

  void _pump() {
    while (_active < 2 && _queue.isNotEmpty) {
      final job = _queue.removeLast();
      _active++;
      unawaited(_read(job));
    }
  }

  Future<void> _read(_ImageJob job) async {
    Uint8List? bytes;
    try {
      final encoded = await retryDatabaseBusy(
        () => readCatalogImage(db, job.key),
      );
      if (encoded != null) bytes = base64Decode(encoded);
    } catch (_) {
      // Image failure must not interrupt a sale or make the catalogue unusable.
    }
    if (job.generation != _generation) bytes = null;
    if (identical(_cache[job.key], job.result.future)) {
      if (bytes == null) {
        _cache.remove(job.key);
      } else {
        _sizes[job.key] = bytes.length;
        _bytes += bytes.length;
        _trim();
      }
    }
    job.result.complete(bytes);
    _active--;
    _pump();
  }

  void clear() {
    _generation++;
    _cache.clear();
    _sizes.clear();
    _bytes = 0;
    for (final job in _queue) {
      job.result.complete(null);
    }
    _queue.clear();
  }
}
