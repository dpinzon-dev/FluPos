import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/database_retry.dart';

class _ImageJob {
  _ImageJob(this.key, this.generation, this.priority);
  final String key;
  final int generation;
  bool priority;
  bool active = false;
  final result = Completer<Uint8List?>();
}

/// Decode requested thumbnails with a bounded cache, product queue and concurrency.
class CatalogImageLoader {
  CatalogImageLoader(this.db);
  final DatabaseExecutor db;
  final _cache = <String, Future<Uint8List?>>{};
  final _sizes = <String, int>{};
  final _jobs = <String, _ImageJob>{};
  final _queue = <_ImageJob>[];
  final _priorityQueue = <_ImageJob>[];
  var _active = 0;
  var _activePriority = 0;
  var _pumpScheduled = false;
  var _bytes = 0;
  var _generation = 0;

  Future<Uint8List?> load(String key, {bool priority = false}) {
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      if (priority) _promote(_jobs[key]);
      return cached;
    }
    // An LRU eviction must not duplicate an already queued/active read.
    final pending = _jobs[key];
    if (pending != null) {
      _cache[key] = pending.result.future;
      if (priority) _promote(pending);
      _trim();
      return pending.result.future;
    }
    final job = _ImageJob(key, _generation, priority);
    _jobs[key] = job;
    _cache[key] = job.result.future;
    (priority ? _priorityQueue : _queue).add(job);
    // Only product requests may expire when scrolling. Category icons must not
    // disappear because a later batch of product photos fills the queue.
    while (_queue.length > 32) {
      final obsolete = _queue.removeAt(0);
      _cache.remove(obsolete.key);
      _jobs.remove(obsolete.key);
      obsolete.result.complete(null);
    }
    _trim();
    _schedulePump();
    return job.result.future;
  }

  void _promote(_ImageJob? job) {
    if (job == null || job.priority) return;
    job.priority = true;
    if (job.active) {
      _activePriority++;
    } else {
      _queue.remove(job);
      _priorityQueue.add(job);
    }
    _schedulePump();
  }

  void _schedulePump() {
    if (_pumpScheduled) return;
    _pumpScheduled = true;
    // Gather requests from the current widget build before choosing any photo,
    // including when a product widget was built before a category widget.
    scheduleMicrotask(() {
      _pumpScheduled = false;
      _pump();
    });
  }

  void _trim() {
    while (_cache.length > 64 || _bytes > 4 * 1024 * 1024) {
      final key = _cache.keys.first;
      _cache.remove(key);
      _bytes -= _sizes.remove(key) ?? 0;
    }
  }

  void _pump() {
    while (_active < 2 && _priorityQueue.isNotEmpty) {
      _start(_priorityQueue.removeAt(0));
    }
    // Finish the icons already in flight before starting product photos.
    if (_priorityQueue.isNotEmpty || _activePriority > 0) return;
    while (_active < 2 && _queue.isNotEmpty) {
      _start(_queue.removeLast());
    }
  }

  void _start(_ImageJob job) {
    job.active = true;
    _active++;
    if (job.priority) _activePriority++;
    unawaited(_read(job));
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
    if (identical(_jobs[job.key], job)) _jobs.remove(job.key);
    if (job.priority) _activePriority--;
    _active--;
    _schedulePump();
  }

  void clear() {
    _generation++;
    _cache.clear();
    _sizes.clear();
    _bytes = 0;
    _jobs.clear();
    for (final job in [..._queue, ..._priorityQueue]) {
      job.result.complete(null);
    }
    _queue.clear();
    _priorityQueue.clear();
  }
}
