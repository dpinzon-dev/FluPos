import 'dart:async';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/catalog/scanner_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

class _Camera extends MobileScannerPlatform {
  final captures = StreamController<BarcodeCapture?>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => captures.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async =>
      const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back,
        currentTorchMode: TorchState.off,
        size: Size(640, 480),
      );

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() => captures.close();
}

class _Register extends Register {
  _Register() {
    catalog = Catalog({
      'config': 1,
      'session': 2,
      'currency': 'COP',
      'decimals': 0,
      'precision': 1,
      'rules': [],
      'products': [
        {'id': 1, 'display_name': 'Encontrado', 'lst_price': 1000},
      ],
    });
  }

  @override
  Future<PosRecord?> lookupBarcode(String code) async => switch (code) {
    'unavailable' => {
      'id': 2,
      'display_name': 'No vendible',
      'unsupported': true,
    },
    'valid' => {'id': 1, 'display_name': 'Encontrado'},
    'disconnected' => throw const OdooError('Sin conexión con Odoo'),
    _ => null,
  };

  @override
  bool addScannedProduct(PosRecord product, {double? weight}) {
    final id = product['id'] as int;
    cart[id] = (cart[id] ?? 0) + 1;
    return true;
  }
}

void main() {
  testWidgets('el escáner distingue errores, aciertos y lecturas repetidas', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final camera = _Camera();
    final previousCamera = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = camera;
    addTearDown(() {
      MobileScannerPlatform.instance = previousCamera;
      MobileScannerController.resetPlatformSessionOwner();
    });
    const channel = MethodChannel('flupos/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => calls.add(call),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final register = _Register();
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ScannerPage(
          register: register,
          onWeightedProduct: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> detect(String? code) async {
      camera.captures.add(BarcodeCapture(barcodes: [Barcode(rawValue: code)]));
      await tester.pump();
      await tester.pump();
    }

    camera.captures.add(const BarcodeCapture());
    await tester.pump();
    expect(calls, isEmpty);
    await detect('unknown');
    expect(find.text('Código sin producto: unknown'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await detect('unknown');
    expect(calls, hasLength(1));
    await detect('unavailable');
    await detect(null);
    await detect('disconnected');
    await detect('valid');
    expect(calls.map((call) => call.method), everyElement('scanFeedback'));
    expect(calls.map((call) => call.arguments['error']), [
      true,
      true,
      true,
      true,
      false,
    ]);
    expect(register.cart, {1: 1});
    expect(find.text('Encontrado'), findsOneWidget);
    expect(find.text('×1'), findsOneWidget);
    expect(find.text('Precio unitario · COP 1.000'), findsOneWidget);
    expect(find.text('Total · COP 1.000'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    expect(find.text('Volver al carrito').hitTestable(), findsOneWidget);
    await detect('unknown');
    await detect('valid');
    expect(find.text('×2'), findsOneWidget);
    expect(find.text('Total · COP 2.000'), findsOneWidget);
    expect(register.cart, {1: 2});

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
