// Build only with catalog_image_benchmark.gradle. No Odoo server is contacted.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart'
    as current;
import 'package:flu_pos/presentation/catalog/cached_product_image.dart'
    as current;
import 'image_benchmark_baseline/product_tile_assets.dart' as baseline;
import 'image_benchmark_baseline/cached_product_image.dart' as baseline;

const count = 600;
const visibleCount = 6;

@pragma('vm:entry-point')
Future<void> checkRegisterInBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  await const MethodChannel(
    'flupos/background_register',
  ).invokeMethod<void>('finished');
}

Future<Uint8List> fixturePng(int id) async {
  const size = 128;
  final pixels = Uint8List(size * size * 4), random = Random(id);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final offset = (y * size + x) * 4;
      pixels[offset] = (x * 2 + id) % 256;
      pixels[offset + 1] = (y * 2 + id * 7) % 256;
      pixels[offset + 2] = (x + y + random.nextInt(32)) % 256;
      pixels[offset + 3] = 255;
    }
  }
  final decoded = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    size,
    size,
    ui.PixelFormat.rgba8888,
    decoded.complete,
  );
  final image = await decoded.future;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return Uint8List.fromList(png!.buffer.asUint8List());
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final path = (await getDatabasesPath()).replaceAll('\\', '/');
  if (!path.contains('/com.flupos.imagebench/')) {
    throw StateError('Benchmark requires its isolated Android application ID.');
  }
  final db = await openDatabase('$path/image-benchmark.db');
  await createCatalogImages(db);
  final total = Sqflite.firstIntValue(
    await db.rawQuery('SELECT COUNT(*) FROM catalog_image_meta'),
  )!;
  if (total != count) {
    await db.transaction((txn) async {
      await txn.delete('catalog_image_chunks');
      await txn.delete('catalog_image_meta');
      var batch = txn.batch();
      for (var id = 0; id < count; id++) {
        final encoded = utf8.encode(base64Encode(await fixturePng(id)));
        batch.insert('catalog_image_meta', {
          'image_key': 'bench-$id',
          'bytes': encoded.length,
        });
        for (
          var offset = 0;
          offset < encoded.length;
          offset += imageChunkBytes
        ) {
          batch.insert('catalog_image_chunks', {
            'image_key': 'bench-$id',
            'part': offset ~/ imageChunkBytes,
            'payload': Uint8List.fromList(
              encoded.sublist(
                offset,
                min(offset + imageChunkBytes, encoded.length),
              ),
            ),
          });
        }
        if (id % 16 == 15) {
          await batch.commit(noResult: true);
          batch = txn.batch();
        }
      }
      await batch.commit(noResult: true);
    });
    print('FLUPOS_IMAGE_BENCH_SEEDED $count');
    runApp(
      const MaterialApp(home: Scaffold(body: Text('Benchmark fixture seeded'))),
    );
    return;
  }
  final bytes = Sqflite.firstIntValue(
    await db.rawQuery('SELECT SUM(bytes) FROM catalog_image_meta'),
  )!;
  final state = BenchmarkState(db, bytes);
  binding.addTimingsCallback(state.timings);
  runApp(
    MaterialApp(
      theme: ThemeData(colorSchemeSeed: const Color(0xFF714B67)),
      home: BenchmarkPage(state: state),
    ),
  );
}

class MeasuredLoader extends CatalogImageLoader {
  MeasuredLoader(super.db, this.result);
  final Sample result;
  final seen = <String>{};
  @override
  Future<Uint8List?> load(String key, {bool priority = false}) {
    if (seen.add(key)) {
      result.requested++;
      return super.load(key, priority: priority).then((bytes) {
        if (bytes != null) {
          result.bytesReady++;
          result.firstBytesMs ??= result.watch.elapsedMicroseconds / 1000;
          result.lastBytesMs = result.watch.elapsedMicroseconds / 1000;
        }
        return bytes;
      });
    }
    return super.load(key, priority: priority);
  }
}

class Sample {
  Sample(this.variant, this.warmup);
  final String variant;
  final bool warmup;
  final watch = Stopwatch(), finished = Completer<void>();
  final builds = <double>[], rasters = <double>[];
  int requested = 0,
      bytesReady = 0,
      firstNames = 0,
      firstLabels = 0,
      maximumRss = 0;
  double? firstBytesMs, lastBytesMs, firstFrameMs, firstPhotoMs, allPhotosMs;
  int paintedPhotos = 0;
  double median(List<double> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  Map<String, dynamic> json(int storedBytes) => {
    'variant': variant,
    'warmup': warmup,
    'products': count,
    'stored_base64_bytes': storedBytes,
    'visible_products': visibleCount,
    'first_catalog_frame_ms': firstFrameMs,
    'first_frame_image_area_names': firstNames,
    'first_frame_labels_below_images': firstLabels,
    'first_bytes_ms': firstBytesMs,
    'all_bytes_ms': lastBytesMs,
    'first_photo_frame_ms': firstPhotoMs,
    'all_photo_frames_ms': allPhotosMs,
    'requested_images': requested,
    'loaded_images': bytesReady,
    'rendered_photos': paintedPhotos,
    'maximum_rss_bytes': maximumRss,
    'build_median_ms': median(builds),
    'raster_median_ms': median(rasters),
    'frames': builds.length,
  };
}

class BenchmarkState {
  BenchmarkState(this.db, this.storedBytes);
  final Database db;
  final int storedBytes;
  Sample? active;
  void timings(List<ui.FrameTiming> timings) {
    final result = active;
    if (result == null) return;
    for (final frame in timings) {
      result.builds.add(frame.buildDuration.inMicroseconds / 1000);
      result.rasters.add(frame.rasterDuration.inMicroseconds / 1000);
    }
  }
}

class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key, required this.state});
  final BenchmarkState state;
  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage> {
  Sample? result;
  MeasuredLoader? loader;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run());
  }

  Future<void> run() async {
    for (var sample = 0; sample < 10; sample++) {
      setState(() {
        result = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      loader?.clear();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final next = Sample(sample.isEven ? 'before' : 'after', sample < 2);
      loader = MeasuredLoader(widget.state.db, next);
      widget.state.active = next;
      final rss = Timer.periodic(const Duration(milliseconds: 10), (_) {
        next.maximumRss = max(next.maximumRss, ProcessInfo.currentRss);
      });
      next.watch.start();
      setState(() {
        result = next;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => observe(next));
      await next.finished.future.timeout(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      rss.cancel();
      widget.state.active = null;
      print(
        'FLUPOS_IMAGE_BENCH_RESULT ${jsonEncode(next.json(widget.state.storedBytes))}',
      );
    }
    print('FLUPOS_IMAGE_BENCH_DONE');
  }

  void observe(Sample next) {
    if (!mounted || !identical(result, next)) return;
    var photos = 0, names = 0, labels = 0;
    void inspect(Element element) {
      final widget = element.widget;
      if (element is RenderObjectElement &&
          element.renderObject is RenderImage &&
          (element.renderObject as RenderImage).image != null) {
        photos++;
      }
      if (widget is current.ProductImagePlaceholder) names++;
      if (widget is Text && widget.data?.startsWith('Producto ') == true) {
        labels++;
      }
      element.visitChildElements(inspect);
    }

    (context as Element).visitChildElements(inspect);
    final elapsed = next.watch.elapsedMicroseconds / 1000;
    if (next.firstFrameMs == null) {
      next.firstFrameMs = elapsed;
      next.firstNames = names;
      next.firstLabels = labels;
    }
    if (photos > 0) next.firstPhotoMs ??= elapsed;
    next.paintedPhotos = photos;
    if (photos == visibleCount && next.allPhotosMs == null) {
      next.allPhotosMs = elapsed;
      next.finished.complete();
    }
    if (!next.finished.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => observe(next));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sample = result;
    Widget child = sample == null
        ? const SizedBox.shrink()
        : GridView.count(
            padding: const EdgeInsets.all(12),
            crossAxisCount: 2,
            childAspectRatio: .85,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (var index = 0; index < visibleCount; index++)
                sample.variant == 'before'
                    ? baseline.ProductTile(
                        name: 'Producto $index',
                        image: {imageReferenceField: 'bench-$index'},
                        price: r'$ 10.000',
                        stock: '10',
                        cartQuantity: null,
                        weighted: false,
                        onTap: () {},
                      )
                    : current.ProductTile(
                        name: 'Producto $index',
                        productId: index,
                        colorHex: index.isEven ? '#6A9DC5' : null,
                        image: {imageReferenceField: 'bench-$index'},
                        price: r'$ 10.000',
                        stock: '10',
                        cartQuantity: null,
                        weighted: false,
                        onTap: () {},
                      ),
            ],
          );
    if (sample != null) {
      child = sample.variant == 'before'
          ? baseline.CatalogImageScope(loader: loader, child: child)
          : current.CatalogImageScope(loader: loader, child: child);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Isolated image benchmark')),
      body: child,
    );
  }
}
