// Build only with tool/startup_benchmark.gradle. Never contacts a live Odoo.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/odoo_credentials.dart';
import 'package:flu_pos/data/register_database.dart';
import 'package:flu_pos/domain/catalog_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

@pragma('vm:entry-point')
Future<void> checkRegisterInBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  await const MethodChannel(
    'flupos/background_register',
  ).invokeMethod<void>('finished');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Startup benchmark'))),
    ),
  );
  final path = (await getDatabasesPath()).replaceAll('\\', '/');
  if (!path.contains('/com.flupos.startupbench/')) {
    throw StateError('Requires the isolated com.flupos.startupbench package.');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 33279);
  server.listen((request) async {
    await request.drain<void>();
    request.response.headers.contentType = ContentType.json;
    if (request.uri.path == '/json/2/res.users/context_get') {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      request.response.write(jsonEncode({'uid': 17}));
    } else {
      request.response.statusCode = 503;
      request.response.write(
        jsonEncode({'message': 'Benchmark: sync disabled'}),
      );
    }
    await request.response.close();
  });
  const profile = {
    'url': 'http://127.0.0.1:33279',
    'db': 'benchmark',
    'uid': 17,
  };
  if (!await File('$path/flupos.db').exists()) {
    final db = await openRegisterDatabase();
    final data = {
      'config': 7,
      'name': 'Benchmark',
      'session': 51,
      'company': 1,
      'currency': 'COP',
      'decimals': 2,
      'precision': .01,
      'categories': [],
      'customers': [],
      'methods': [],
      'rules': [],
      'products': [
        for (var id = 1; id <= 600; id++)
          {
            'id': id,
            'display_name': switch (id) {
              1 => 'Queso campesino 500 g',
              2 => 'Arroz blanco 500 g',
              3 => 'Champiñones 250 g',
              4 => 'Almidón agrio 500 g',
              5 => 'Café molido 250 g',
              _ => 'Producto $id',
            },
            'default_code': 'REF-$id',
            'barcode': '770${id.toString().padLeft(8, '0')}',
            'lst_price': 1000,
            'pos_categ_ids': [],
            'image_128': '${'A' * 16376}${id.toString().padLeft(8, '0')}',
          },
      ],
    };
    final payload = jsonEncode({
      'amount_paid': 20000,
      'amount_total': 20000,
      'session_id': 51,
      'receipt_local_code': 'C7-DEMO',
      'date_order': '2026-11-27 12:00:00',
      'lines': [
        for (var i = 0; i < 30; i++)
          [
            0,
            0,
            {
              'product_id': i + 1,
              'full_product_name': 'Producto de prueba $i',
              'qty': 1,
              'price_unit': 1000,
              'price_subtotal': 1000,
              'price_subtotal_incl': 1000,
              'discount': 0,
            },
          ],
      ],
    });
    await db.transaction((txn) async {
      await writeCachedRegister(txn, jsonEncode(profile), jsonEncode(data));
      final batch = txn.batch();
      for (var i = 0; i < 3000; i++) {
        batch.insert('outbox', {
          'uuid': 'benchmark-$i',
          'date': '2026-11-27 12:00:00',
          'payload': payload,
          'remote': 'POS/$i',
          'blocked': 0,
          'config': 7,
          'scope': registerScope(profile),
        });
      }
      await batch.commit(noResult: true);
    });
    await const OdooCredentials().save(profile, 'benchmark-only');
    await db.close();
    print('FLUPOS_BENCH_SEEDED products=600 history=3000');
    await server.close(force: true);
    return;
  }
  final stages = <String, double>{};
  var peakRss = ProcessInfo.currentRss;
  final register = Register(
    onStartupStage: (name, elapsed) {
      stages[name] = elapsed.inMicroseconds / 1000;
      peakRss = math.max(peakRss, ProcessInfo.currentRss);
    },
  );
  final watch = Stopwatch()..start();
  var previous = 0;
  var maxGap = 0;
  final heartbeat = Timer.periodic(const Duration(milliseconds: 10), (_) {
    final now = watch.elapsedMilliseconds;
    maxGap = math.max(maxGap, now - previous);
    previous = now;
    peakRss = math.max(peakRss, ProcessInfo.currentRss);
  });
  await register.open();
  watch.stop();
  heartbeat.cancel();
  maxGap = math.max(maxGap, watch.elapsedMilliseconds - previous);
  peakRss = math.max(peakRss, ProcessInfo.currentRss);
  print(
    'FLUPOS_BENCH_RESULT ${jsonEncode({'total_ms': watch.elapsedMicroseconds / 1000, 'stages_ms': stages, 'max_timer_gap_ms': maxGap, 'peak_rss_mb': peakRss / (1024 * 1024), 'history': register.history.length, 'products': register.catalog!.products.length, 'requires_sign_in': register.requiresSignIn})}',
  );
  final pageWatch = Stopwatch()..start();
  final page = await register.ticketPage();
  pageWatch.stop();
  final oldest = await register.ticketPage(query: 'POS/0');
  final db = await openRegisterDatabase();
  final stored = (await db.rawQuery(
    'SELECT COUNT(*) AS n FROM outbox',
  )).single['n'];
  print(
    'FLUPOS_BENCH_PAGE ${jsonEncode({'first_page_ms': pageWatch.elapsedMicroseconds / 1000, 'rows': page.rows.length, 'has_more': page.hasMore, 'stored': stored, 'oldest_found': oldest.rows.any((r) => r['remote'] == 'POS/0')})}',
  );
  final navigation = CatalogNavigation(register.catalog!.categories, []);
  final imageKeys = register.catalog!.products
      .take(6)
      .map((p) => catalogImageKey(p['image_128']))
      .whereType<String>()
      .toList();
  final imageWatch = Stopwatch()..start();
  final visibleImages = await Future.wait(
    imageKeys.map((key) => register.catalogImages!.load(key)),
  );
  imageWatch.stop();
  final imageCount = (await db.rawQuery(
    'SELECT COUNT(*) AS n FROM catalog_image_meta',
  )).single['n'];
  print(
    'FLUPOS_BENCH_IMAGES ${jsonEncode({'requested': imageKeys.length, 'loaded': visibleImages.where((b) => b != null).length, 'stored': imageCount, 'first_visible_ms': imageWatch.elapsedMicroseconds / 1000})}',
  );
  const queries = [
    'queso campesino',
    'campesino queso',
    'almidon',
    'cafe',
    'aroz',
    'queso 250',
    'REF-1',
    'producto 590',
  ];
  final searchTimes = <String, Object?>{};
  for (final query in queries) {
    final timings = <int>[];
    var count = 0;
    var cold = 0;
    var suggestions = <String>[];
    for (var iteration = 0; iteration < 50; iteration++) {
      final timer = Stopwatch()..start();
      final result = navigation.searchProducts(
        register.catalog!,
        search: query,
      );
      final groups = navigation.productGroups(
        register.catalog!,
        search: query,
        result: result,
      );
      timer.stop();
      if (iteration == 0) cold = timer.elapsedMicroseconds;
      count = groups.fold(0, (sum, group) => sum + group.length);
      suggestions = result.suggestions.map((s) => s.query).toList();
      timings.add(timer.elapsedMicroseconds);
    }
    timings.sort();
    searchTimes[query] = {
      'median_us': timings[25],
      'cold_us': cold,
      'p95_us': timings[47],
      'matches': count,
      'suggestions': suggestions,
    };
  }
  print('FLUPOS_BENCH_SEARCH ${jsonEncode(searchTimes)}');
  await register.sync();
  register.dispose();
  await server.close(force: true);
}
