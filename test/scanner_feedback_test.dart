import 'dart:async';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/scanner_mode.dart';
import 'package:flu_pos/presentation/catalog/scanner_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

class _Camera extends MobileScannerPlatform {
  final captures = StreamController<BarcodeCapture?>.broadcast();
  final focusPoints = <Offset>[];
  Object? focusError;
  Future<void>? pendingFocus;

  @override
  Future<void> setFocusPoint(Offset position) async {
    focusPoints.add(position);
    if (focusError != null) throw focusError!;
    await pendingFocus;
  }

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
  Future<void> stop() async {}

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
        {'id': 3, 'display_name': 'Otro producto', 'lst_price': 2000},
      ],
    });
  }

  final lookups = <String>[];
  Future<PosRecord?>? pendingLookup;

  @override
  Future<PosRecord?> lookupBarcode(String code) async {
    lookups.add(code);
    if (pendingLookup != null) return pendingLookup;
    return switch (code) {
      'unavailable' => {
        'id': 2,
        'display_name': 'No vendible',
        'unsupported': true,
      },
      'valid' => {'id': 1, 'display_name': 'Encontrado'},
      'weighted' => {'id': 4, 'display_name': 'Pesable', 'to_weight': true},
      'disconnected' => throw const OdooError('Sin conexión con Odoo'),
      _ => null,
    };
  }

  @override
  bool addScannedProduct(PosRecord product, {double? weight}) {
    final id = product['id'] as int;
    cart[id] = (cart[id] ?? 0) + 1;
    activeOrder.lastScannedProductId = id;
    notifyListeners();
    return true;
  }

  @override
  void quantity(int id, int delta) {
    if (number(cart[id]) + delta < 1) return;
    cart[id] = number(cart[id]) + delta;
    notifyListeners();
  }

  @override
  void removeProduct(int id) {
    cart.remove(id);
    activeOrder.lastScannedProductId = null;
    notifyListeners();
  }

  void displayOrder(ActiveOrder order) {
    activeOrders = [order];
    activeOrderId = order.id;
    notifyListeners();
  }
}

void main() {
  Future<({_Camera camera, _Register register, List<MethodCall> calls})> mount(
    WidgetTester tester, {
    ScannerMode mode = ScannerMode.tap,
    Future<bool> Function(PosRecord)? weighted,
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final camera = _Camera();
    final old = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = camera;
    addTearDown(() {
      MobileScannerPlatform.instance = old;
      MobileScannerController.resetPlatformSessionOwner();
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('flupos/device');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => calls.add(call),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final register = _Register()..scannerMode = mode;
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ScannerPage(
          register: register,
          onWeightedProduct: weighted ?? (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (camera: camera, register: register, calls: calls);
  }

  Future<void> detect(WidgetTester tester, _Camera camera, String code) async {
    camera.captures.add(BarcodeCapture(barcodes: [Barcode(rawValue: code)]));
    await tester.pump();
    await tester.pump();
  }

  final trigger = find.byKey(const ValueKey('scanner-trigger'));

  testWidgets('tocar dentro y fuera del marco enfoca sin moverlo ni escanear', (
    tester,
  ) async {
    final state = await mount(tester);
    final preview = find.byKey(const ValueKey('scanner-preview'));
    final frame = find.byWidgetPredicate(
      (widget) => widget is GestureDetector && widget.onPanUpdate != null,
    );
    final previewRect = tester.getRect(preview);
    final originalFrame = tester.getRect(frame);
    await tester.tap(frame);
    await tester.pump();
    final expected = originalFrame.center - previewRect.topLeft;
    expect(state.camera.focusPoints, hasLength(1));
    expect(
      state.camera.focusPoints.single.dx,
      closeTo(expected.dx / previewRect.width, .001),
    );
    expect(
      state.camera.focusPoints.single.dy,
      closeTo(expected.dy / previewRect.height, .001),
    );
    expect(tester.getRect(frame), originalFrame);
    expect(
      find.byKey(const ValueKey('scanner-focus-indicator')),
      findsOneWidget,
    );
    await detect(tester, state.camera, 'valid');
    expect(state.register.lookups, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('scanner-focus-indicator')), findsNothing);

    await tester.tap(trigger);
    expect(state.camera.focusPoints, hasLength(1));
    await tester.tapAt(previewRect.topLeft + const Offset(10, 10));
    await tester.pump();
    expect(state.camera.focusPoints, hasLength(2));
    expect(
      state.camera.focusPoints.last.dx,
      closeTo(10 / previewRect.width, .001),
    );
    expect(
      state.camera.focusPoints.last.dy,
      closeTo(10 / previewRect.height, .001),
    );
    expect(tester.getRect(frame), originalFrame);
    expect(find.text('Cancelar lectura'), findsOneWidget);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, {1: 1});
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('un fallo de enfoque no impide seguir escaneando', (
    tester,
  ) async {
    final state = await mount(tester);
    state.camera.focusError = PlatformException(code: 'focus_unavailable');
    await tester.tap(find.byKey(const ValueKey('scanner-preview')));
    await tester.pumpAndSettle();
    expect(
      find.text('No se pudo ajustar el enfoque. Inténtalo de nuevo.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, {1: 1});
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cerrar el escáner ignora un fallo tardío de enfoque', (
    tester,
  ) async {
    final state = await mount(tester);
    final pending = Completer<void>();
    state.camera.pendingFocus = pending.future;
    await tester.tap(find.byKey(const ValueKey('scanner-preview')));
    await tester.pump();
    expect(state.camera.focusPoints, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    pending.completeError(PlatformException(code: 'camera_stopped'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'por defecto espera un toque y solo procesa un código por pulsación',
    (tester) async {
      final state = await mount(tester);
      expect(state.register.scannerMode, ScannerMode.tap);
      expect(state.register.scannerSeconds, 8);
      expect(tester.getCenter(trigger).dx, closeTo(180, .1));
      state.register.leftHanded = true;
      state.register.displayOrder(state.register.activeOrder);
      await tester.pump();
      expect(tester.getCenter(trigger).dx, closeTo(180, .1));
      await detect(tester, state.camera, 'valid');
      expect(state.register.lookups, isEmpty);
      expect(state.calls, isEmpty);
      await tester.tap(trigger);
      state.camera.captures.add(
        BarcodeCapture(barcodes: [Barcode(rawValue: 'valid')]),
      );
      state.camera.captures.add(
        BarcodeCapture(barcodes: [Barcode(rawValue: 'valid')]),
      );
      await tester.pumpAndSettle();
      expect(state.register.cart, {1: 1});
      expect(state.register.lookups, ['valid']);
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 1});
      await tester.tap(trigger);
      await detect(tester, state.camera, 'valid');
      expect(
        state.register.cart,
        {1: 2},
        reason: 'Una nueva pulsación permite repetir sin esperar.',
      );
      expect(state.calls, hasLength(2));
      expect(trigger.hitTestable(), findsOneWidget);
      expect(find.text('Volver al carrito').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('un error, cancelar o agotar el tiempo deja la lectura pausada', (
    tester,
  ) async {
    final state = await mount(tester);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'unknown');
    expect(state.calls.single.arguments['error'], isTrue);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, isEmpty);
    await tester.tap(trigger);
    await tester.pump();
    expect(find.text('Cancelar lectura'), findsOneWidget);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, isEmpty);
    state.register.scannerSeconds = 12;
    await tester.tap(trigger);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Cancelar lectura'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Cancelar lectura'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(
      find.text('No se detectó un código. Vuelve a intentarlo.'),
      findsOneWidget,
    );
    await detect(tester, state.camera, 'valid');
    expect(state.register.lookups, ['unknown']);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'mantener pulsado lee hasta soltar y cancelar el gesto también pausa',
    (tester) async {
      final state = await mount(tester, mode: ScannerMode.hold);
      await detect(tester, state.camera, 'valid');
      expect(state.register.lookups, isEmpty);
      final gesture = await tester.startGesture(tester.getCenter(trigger));
      await tester.pump(const Duration(milliseconds: 600));
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 1});
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 1});
      await gesture.up();
      await tester.pump();
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 1});
      final cancelled = await tester.startGesture(tester.getCenter(trigger));
      await tester.pump(const Duration(milliseconds: 600));
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 2});
      await cancelled.cancel();
      await tester.pump();
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 2});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('el modo automático puede pausarse y reanudarse explícitamente', (
    tester,
  ) async {
    final state = await mount(tester, mode: ScannerMode.automatic);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, isEmpty);
    expect(find.text('Reanudar escaneo'), findsOneWidget);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, {1: 1});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'cambiar de orden invalida consultas pendientes aunque luego se vuelva a ella',
    (tester) async {
      final state = await mount(tester);
      final pending = Completer<PosRecord?>();
      state.register.pendingLookup = pending.future;
      final original = state.register.activeOrder;
      await tester.tap(trigger);
      await detect(tester, state.camera, 'valid');
      state.register.displayOrder(ActiveOrder(2));
      state.register.displayOrder(original);
      pending.complete({'id': 1, 'display_name': 'Encontrado'});
      await tester.pumpAndSettle();
      expect(state.register.cart, isEmpty);
      expect(state.calls, isEmpty);
      await detect(tester, state.camera, 'valid');
      expect(state.register.lookups, ['valid']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('al salir y volver a la app no se reanuda una lectura anterior', (
    tester,
  ) async {
    final state = await mount(tester);
    final pending = Completer<PosRecord?>();
    state.register.pendingLookup = pending.future;
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    pending.complete({'id': 1, 'display_name': 'Encontrado'});
    await tester.pumpAndSettle();
    expect(state.register.cart, isEmpty);
    state.register.pendingLookup = null;
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, isEmpty);
    await tester.tap(trigger);
    await detect(tester, state.camera, 'valid');
    expect(state.register.cart, {1: 1});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mover el marco cancela la lectura armada', (tester) async {
    final state = await mount(tester);
    await tester.tap(trigger);
    final frame = find.byWidgetPredicate(
      (widget) => widget is GestureDetector && widget.onPanUpdate != null,
    );
    final original = tester.getRect(frame);
    await tester.drag(frame, const Offset(70, 30));
    await tester.pumpAndSettle();
    expect(tester.getRect(frame), isNot(original));
    expect(state.camera.focusPoints, isEmpty);
    await detect(tester, state.camera, 'valid');
    expect(state.register.lookups, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'abrir la cantidad pesable pausa el automático hasta nueva orden de lectura',
    (tester) async {
      final quantity = Completer<bool>();
      final state = await mount(
        tester,
        mode: ScannerMode.automatic,
        weighted: (_) => quantity.future,
      );
      await detect(tester, state.camera, 'weighted');
      await detect(tester, state.camera, 'valid');
      expect(state.register.lookups, ['weighted']);
      quantity.complete(false);
      await tester.pumpAndSettle();
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, isEmpty);
      await tester.tap(trigger);
      await detect(tester, state.camera, 'valid');
      expect(state.register.cart, {1: 1});
      await tester.pumpWidget(const SizedBox());
    },
  );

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
    final register = _Register()..scannerMode = ScannerMode.automatic;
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

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Encontrado'), findsOneWidget);
    await tester.tap(find.byTooltip('Añadir una unidad'));
    await tester.pump();
    expect(register.cart, {1: 3});
    expect(find.text('Total · COP 3.000'), findsOneWidget);
    await tester.tap(find.byTooltip('Quitar una unidad'));
    await tester.pump();
    expect(register.cart, {1: 2});
    final firstOrder = register.activeOrder;
    register.displayOrder(
      ActiveOrder(2, items: {3: 1}, lastScannedProductId: 3),
    );
    await tester.pump();
    expect(find.text('Otro producto'), findsOneWidget);
    expect(find.text('Encontrado'), findsNothing);
    register.displayOrder(firstOrder);
    await tester.pump();
    expect(find.text('Encontrado'), findsOneWidget);
    await tester.tap(find.byTooltip('Eliminar producto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(register.cart, {1: 2});
    await tester.tap(find.byTooltip('Eliminar producto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();
    expect(register.cart, isEmpty);
    expect(find.text('Encontrado'), findsNothing);
    register.displayOrder(ActiveOrder(3));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_outline), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
