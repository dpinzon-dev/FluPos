import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/scanner_mode.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/catalog/last_scanned_card.dart';
import 'package:flu_pos/presentation/top_notice.dart';

class ScannerPage extends StatefulWidget {
  const ScannerPage({
    super.key,
    required this.register,
    required this.onWeightedProduct,
  });
  final Register register;
  final Future<bool> Function(PosRecord) onWeightedProduct;
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> with WidgetsBindingObserver {
  final camera = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 150,
  );
  String? lastCode;
  DateTime? lastSeen;
  Timer? noticeTimer;
  String? notice;
  ActiveOrder? noticeOrder;
  late ActiveOrder observedOrder;
  late ScannerMode observedMode;
  Timer? readTimer;
  Timer? focusTimer;
  Offset? focusPoint;
  int focusRequest = 0;
  bool armed = false;
  bool holding = false;
  bool automaticActive = false;
  bool foreground = true;
  final triggerPointers = <int>{};
  int? holdingPointer;
  bool suppressPhysicalTap = false;
  int generation = 0;
  ScannerMode get mode => widget.register.scannerMode;
  bool get reading => armed || holding || automaticActive;
  bool get canTrigger =>
      foreground &&
      !editing &&
      !movingWindow &&
      camera.value.isRunning &&
      widget.register.canSell &&
      !widget.register.saving &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    observedOrder = widget.register.activeOrder;
    observedMode = mode;
    foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    automaticActive = mode == ScannerMode.automatic && foreground;
    WidgetsBinding.instance.addObserver(this);
    camera.addListener(cameraChanged);
    widget.register.addListener(registerChanged);
  }

  void pauseReading({bool invalidate = false}) {
    readTimer?.cancel();
    armed = holding = automaticActive = false;
    if (invalidate) {
      generation++;
      triggerPointers.clear();
      holdingPointer = null;
    }
  }

  void cameraChanged() {
    if (!mounted) return;
    if (camera.value.isInitialized &&
        !camera.value.isStarting &&
        !camera.value.isRunning) {
      pauseReading(invalidate: true);
      clearFocus();
    }
    scheduleMicrotask(() {
      if (mounted) setState(() {});
    });
  }

  String get triggerLabel {
    if (editing) return 'Buscando producto…';
    if (armed) return 'Cancelar lectura';
    return switch (mode) {
      ScannerMode.tap => 'Escanear',
      ScannerMode.hold => holding ? 'Escaneando…' : 'Mantener para escanear',
      ScannerMode.automatic =>
        automaticActive ? 'Pausar escaneo' : 'Reanudar escaneo',
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      foreground = state == AppLifecycleState.resumed;
      if (!foreground) {
        pauseReading(invalidate: true);
        clearFocus();
      }
    });
  }

  void resetDuplicateFilter() {
    lastCode = null;
    lastSeen = null;
  }

  void armOnce() {
    if (!canTrigger) return;
    setState(() {
      pauseReading();
      resetDuplicateFilter();
      armed = true;
    });
    readTimer = Timer(Duration(seconds: widget.register.scannerSeconds), () {
      if (!mounted) return;
      final notify =
          armed && foreground && ModalRoute.of(context)?.isCurrent == true;
      setState(pauseReading);
      if (notify) {
        showTopNotice(
          context,
          context.tr('No se detectó un código. Vuelve a intentarlo.'),
        );
      }
    });
  }

  void triggerPressed() {
    if (!canTrigger) return;
    // Pointer holds are handled below. Keyboard and accessibility activation
    // still support one intentional reading without requiring a held finger.
    if (mode == ScannerMode.hold &&
        (suppressPhysicalTap || triggerPointers.isNotEmpty)) {
      return;
    }
    if (mode == ScannerMode.automatic) {
      setState(() {
        if (automaticActive) {
          pauseReading(invalidate: true);
        } else {
          resetDuplicateFilter();
          automaticActive = true;
        }
      });
    } else if (armed) {
      setState(() => pauseReading(invalidate: true));
    } else {
      armOnce();
    }
  }

  void startHolding() {
    if (!canTrigger) return;
    setState(() {
      pauseReading();
      resetDuplicateFilter();
      holding = true;
    });
  }

  void stopHolding() {
    if (mounted && holding) setState(() => holding = false);
  }

  void holdPointerDown(PointerDownEvent event) {
    triggerPointers.add(event.pointer);
    if (holdingPointer == null && triggerPointers.length == 1 && canTrigger) {
      holdingPointer = event.pointer;
      startHolding();
    }
  }

  void holdPointerEnd(PointerEvent event) {
    triggerPointers.remove(event.pointer);
    suppressPhysicalTap = true;
    if (holdingPointer == event.pointer) {
      holdingPointer = null;
      stopHolding();
    }
    // InkWell dispatches its tap later in this same pointer event. Releasing a
    // hold must not accidentally arm a new single reading after the finger lifts.
    scheduleMicrotask(() => suppressPhysicalTap = false);
  }

  void startMoving() {
    setState(() {
      pauseReading(invalidate: true);
      clearFocus();
      movingWindow = true;
    });
  }

  void clearFocus() {
    focusRequest++;
    focusTimer?.cancel();
    focusPoint = null;
  }

  Future<void> focusAt(Offset position, Size previewSize) async {
    if (!mounted ||
        !foreground ||
        movingWindow ||
        !camera.value.isRunning ||
        previewSize.isEmpty ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final point = Offset(
      (position.dx / previewSize.width).clamp(0, 1),
      (position.dy / previewSize.height).clamp(0, 1),
    );
    setState(() {
      clearFocus();
      focusPoint = point;
    });
    final request = focusRequest;
    focusTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(clearFocus);
    });
    try {
      await camera.setFocusPoint(point);
    } catch (_) {
      if (!mounted || request != focusRequest || !foreground) return;
      setState(clearFocus);
      showTopNotice(
        context,
        context.tr('No se pudo ajustar el enfoque. Inténtalo de nuevo.'),
      );
    }
  }

  void registerChanged() {
    if (!mounted) return;
    setState(() {
      if (observedMode != mode ||
          widget.register.saving ||
          !widget.register.canSell) {
        pauseReading(invalidate: true);
        observedMode = mode;
      }
      if (!identical(observedOrder, widget.register.activeOrder)) {
        pauseReading(invalidate: true);
        noticeTimer?.cancel();
        notice = null;
        lastCode = null;
        lastSeen = null;
        observedOrder = widget.register.activeOrder;
      }
    });
  }

  void showResult(String label, {bool error = false}) {
    noticeTimer?.cancel();
    setState(() {
      notice = error ? label : null;
      noticeOrder = widget.register.activeOrder;
    });
    if (error) {
      noticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => notice = null);
      });
    }
  }

  bool editing = false;
  late double windowScale = widget.register.scannerScale;
  Offset windowCenter = const Offset(.5, .45);
  bool movingWindow = false;

  Future<void> scan(BarcodeCapture capture) async {
    if (editing ||
        !foreground ||
        !reading ||
        movingWindow ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        !camera.value.isRunning ||
        widget.register.saving) {
      return;
    }
    final barcode = capture.barcodes.firstOrNull;
    if (barcode == null) return;
    final code = barcode.rawValue;
    final now = DateTime.now();
    final repeatedFrame =
        !armed &&
        code == lastCode &&
        lastSeen != null &&
        now.difference(lastSeen!) < const Duration(milliseconds: 850);
    lastCode = code;
    lastSeen = now;
    if (repeatedFrame) return;
    if (armed) setState(pauseReading);
    final register = widget.register;
    if (!register.canSell) {
      unawaited(playScanFeedback(error: true));
      showResult(
        context.tr('Tu usuario de Odoo no tiene permisos para cobrar.'),
        error: true,
      );
      return;
    }
    if (code == null || code.trim().isEmpty) {
      unawaited(playScanFeedback(error: true));
      showResult(context.tr('No se pudo leer el código.'), error: true);
      return;
    }
    final snapshot = register.catalog!;
    final order = register.activeOrder;
    final requestGeneration = generation;
    var label = context
        .tr('Código sin producto: {code}')
        .replaceFirst('{code}', code);
    var failed = true;
    setState(() => editing = true);
    try {
      final product = await register
          .lookupBarcode(code)
          .timeout(const Duration(seconds: 5));
      if (!mounted ||
          !foreground ||
          requestGeneration != generation ||
          ModalRoute.of(context)?.isCurrent != true ||
          !identical(order, register.activeOrder) ||
          snapshot.config != register.catalog?.config ||
          snapshot.session != register.catalog?.session ||
          !register.canSell ||
          register.saving) {
        return;
      }
      if (product != null) {
        label = product['display_name'] as String;
        if (product['unsupported'] == true) throw const FormatException();
        if (product['to_weight'] == true) {
          setState(pauseReading);
          unawaited(playScanFeedback());
          if (!await widget.onWeightedProduct(product) || !mounted) return;
        } else {
          if (!register.addScannedProduct(product)) {
            throw const OdooError('No disponible');
          }
          unawaited(playScanFeedback());
        }
        failed = false;
      }
    } on FormatException {
      if (!mounted) return;
      label = '$label · ${context.tr('No disponible')}';
    } on OdooError catch (error) {
      if (!mounted) return;
      label = context.tr(error.message);
    } on SocketException {
      if (!mounted) return;
      label = context.tr('Conéctate a Odoo para buscar este código.');
    } on TimeoutException {
      if (!mounted) return;
      label = context.tr('Odoo tardó demasiado en buscar este código.');
    } finally {
      if (mounted) {
        setState(() {
          editing = false;
          lastSeen = DateTime.now();
        });
      }
    }
    if (mounted &&
        foreground &&
        requestGeneration == generation &&
        ModalRoute.of(context)?.isCurrent == true) {
      if (failed) unawaited(playScanFeedback(error: true));
      showResult(label, error: failed);
    }
  }

  Future<void> playScanFeedback({bool error = false}) async {
    try {
      await const MethodChannel(
        'flupos/device',
      ).invokeMethod<void>('scanFeedback', {'error': error});
    } on MissingPluginException {
      await (error
          ? HapticFeedback.heavyImpact()
          : HapticFeedback.mediumImpact());
    } on PlatformException {
      await (error
          ? HapticFeedback.heavyImpact()
          : HapticFeedback.mediumImpact());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    camera.removeListener(cameraChanged);
    widget.register.removeListener(registerChanged);
    noticeTimer?.cancel();
    readTimer?.cancel();
    focusTimer?.cancel();
    unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Escanear código'))),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            children: [
              Text(
                context.tr(
                  'Toca para enfocar · Arrastra el marco para moverlo',
                ),
              ),
              Slider(
                min: .35,
                max: .9,
                value: windowScale,
                onChangeStart: (_) => startMoving(),
                onChangeEnd: (value) async {
                  setState(() => movingWindow = false);
                  try {
                    await widget.register.saveSettings(scanScale: value);
                  } catch (_) {
                    if (!context.mounted) return;
                    showTopNotice(
                      context,
                      context.tr('No se pudo guardar el tamaño del escáner.'),
                    );
                  }
                },
                onChanged: (value) => setState(() => windowScale = value),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              final width = size.width * windowScale;
              final height = (width * .56).clamp(0.0, size.height * .65);
              final window = Rect.fromLTWH(
                (size.width * windowCenter.dx - width / 2).clamp(
                  0.0,
                  size.width - width,
                ),
                (size.height * windowCenter.dy - height / 2).clamp(
                  0.0,
                  size.height - height,
                ),
                width,
                height,
              );
              return GestureDetector(
                key: const ValueKey('scanner-preview'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (event) => focusAt(event.localPosition, size),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: camera,
                      scanWindow: window,
                      onDetect: scan,
                      errorBuilder: (context, _) => Center(
                        child: Text(
                          context.tr(
                            'No se pudo usar la cámara. Revisa el permiso de Android.',
                          ),
                        ),
                      ),
                    ),
                    IgnorePointer(
                      child: ScanWindowOverlay(
                        controller: camera,
                        scanWindow: window,
                        color: const Color(0x38000000),
                        borderColor: Colors.white,
                        borderWidth: 2,
                      ),
                    ),
                    Positioned.fromRect(
                      rect: window,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (_) => startMoving(),
                        onPanUpdate: (event) => setState(() {
                          windowCenter = Offset(
                            ((window.center.dx + event.delta.dx) / size.width)
                                .clamp(
                                  width / size.width / 2,
                                  1 - width / size.width / 2,
                                ),
                            ((window.center.dy + event.delta.dy) / size.height)
                                .clamp(
                                  height / size.height / 2,
                                  1 - height / size.height / 2,
                                ),
                          );
                        }),
                        onPanEnd: (_) => setState(() => movingWindow = false),
                        onPanCancel: () => setState(() => movingWindow = false),
                      ),
                    ),
                    if (focusPoint case final point?)
                      Positioned(
                        left: (point.dx * size.width - 24).clamp(
                          0.0,
                          (size.width - 48).clamp(0.0, double.infinity),
                        ),
                        top: (point.dy * size.height - 24).clamp(
                          0.0,
                          (size.height - 48).clamp(0.0, double.infinity),
                        ),
                        child: IgnorePointer(
                          child: Container(
                            key: const ValueKey('scanner-focus-indicator'),
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.amber, width: 2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (widget.register.lastScannedProduct != null ||
            (notice != null &&
                identical(noticeOrder, widget.register.activeOrder)))
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .4,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child:
                  notice != null &&
                      identical(noticeOrder, widget.register.activeOrder)
                  ? Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFB3261E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: SingleChildScrollView(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  notice!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Listener(
                      onPointerDown: (_) =>
                          setState(() => pauseReading(invalidate: true)),
                      child: LastScannedCard(register: widget.register),
                    ),
            ),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(
                      editing
                          ? 'Buscando producto…'
                          : reading
                          ? 'Lectura activada'
                          : 'Escaneo en pausa',
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.center,
                  child: FractionallySizedBox(
                    widthFactor: .85,
                    child: Listener(
                      onPointerDown: mode == ScannerMode.hold
                          ? holdPointerDown
                          : null,
                      onPointerUp: mode == ScannerMode.hold
                          ? holdPointerEnd
                          : null,
                      onPointerCancel: mode == ScannerMode.hold
                          ? holdPointerEnd
                          : null,
                      child: FilledButton.icon(
                        key: const ValueKey('scanner-trigger'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(double.infinity, 60),
                          textStyle: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                          iconSize: 28,
                        ),
                        onPressed: canTrigger ? triggerPressed : null,
                        icon: Icon(
                          reading
                              ? Icons.pause_circle_outline
                              : Icons.qr_code_scanner,
                        ),
                        label: Text(
                          context.tr(triggerLabel),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      pauseReading(invalidate: true);
                      Navigator.pop(context, true);
                    },
                    icon: const Icon(Icons.shopping_basket_outlined),
                    label: Text(context.tr('Volver al carrito')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
