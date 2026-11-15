import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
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

class _ScannerPageState extends State<ScannerPage> {
  final camera = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 150,
  );
  String? lastCode;
  DateTime? lastSeen;

  bool editing = false;
  late double windowScale = widget.register.scannerScale;
  Offset windowCenter = const Offset(.5, .45);
  bool movingWindow = false;

  Future<void> scan(BarcodeCapture capture) async {
    if (editing ||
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
        code == lastCode &&
        lastSeen != null &&
        now.difference(lastSeen!) < const Duration(milliseconds: 850);
    lastCode = code;
    lastSeen = now;
    if (repeatedFrame) return;
    final register = widget.register;
    if (!register.canSell) return;
    if (code == null || code.trim().isEmpty) {
      unawaited(playScanFeedback(error: true));
      showTopNotice(context, context.tr('No se pudo leer el código.'));
      return;
    }
    final snapshot = register.catalog!;
    final order = register.activeOrder;
    var label = context
        .tr('Código sin producto: {code}')
        .replaceFirst('{code}', code);
    var failed = true;
    editing = true;
    try {
      final product = await register
          .lookupBarcode(code)
          .timeout(const Duration(seconds: 5));
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          !identical(order, register.activeOrder) ||
          snapshot.config != register.catalog?.config ||
          snapshot.session != register.catalog?.session ||
          !register.canSell ||
          register.saving) {
        return;
      }
      if (product != null) {
        final id = product['id'] as int;
        label = product['display_name'] as String;
        if (product['unsupported'] == true) throw const FormatException();
        if (product['to_weight'] == true) {
          unawaited(playScanFeedback());
          if (!await widget.onWeightedProduct(product) || !mounted) return;
          final unit = (product['uom_id'] as List?)?.last ?? '';
          label =
              '$label · ${snapshot.formatInput(register.cart[id].toString())} $unit';
        } else {
          if (!register.addScannedProduct(product)) return;
          unawaited(playScanFeedback());
          label = '$label ×${register.cart[id]}';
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
      editing = false;
      lastSeen = DateTime.now();
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      if (failed) unawaited(playScanFeedback(error: true));
      showTopNotice(context, label);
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
    unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Escanear código'))),
    body: LayoutBuilder(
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
        return Stack(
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
                onPanStart: (_) => movingWindow = true,
                onPanUpdate: (event) => setState(() {
                  windowCenter = Offset(
                    ((window.center.dx + event.delta.dx) / size.width).clamp(
                      width / size.width / 2,
                      1 - width / size.width / 2,
                    ),
                    ((window.center.dy + event.delta.dy) / size.height).clamp(
                      height / size.height / 2,
                      1 - height / size.height / 2,
                    ),
                  );
                }),
                onPanEnd: (_) => movingWindow = false,
                onPanCancel: () => movingWindow = false,
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              top: 12,
              child: Card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    Text(
                      context.tr(
                        'Arrastra el marco para mover la zona de escaneo',
                      ),
                    ),
                    Slider(
                      min: .35,
                      max: .9,
                      value: windowScale,
                      onChangeStart: (_) => movingWindow = true,
                      onChangeEnd: (value) async {
                        movingWindow = false;
                        try {
                          await widget.register.saveSettings(scanScale: value);
                        } catch (_) {
                          if (!context.mounted) return;
                          showTopNotice(
                            context,
                            context.tr(
                              'No se pudo guardar el tamaño del escáner.',
                            ),
                          );
                        }
                      },
                      onChanged: (value) => setState(() => windowScale = value),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
