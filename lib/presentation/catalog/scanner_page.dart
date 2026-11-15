import 'package:flu_pos/domain/pos.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flu_pos/application/register.dart';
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
        !camera.value.isRunning ||
        widget.register.saving) {
      return;
    }
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code == null || code.isEmpty) return;
    final now = DateTime.now();
    final repeatedFrame =
        code == lastCode &&
        lastSeen != null &&
        now.difference(lastSeen!) < const Duration(milliseconds: 850);
    lastCode = code;
    lastSeen = now;
    if (repeatedFrame) return;
    final register = widget.register;
    final catalog = register.catalog!;
    final product = catalog.products
        .where((p) => p['barcode'] == code)
        .firstOrNull;
    var label = context
        .tr('Código sin producto: {code}')
        .replaceFirst('{code}', code);
    if (product != null) {
      final id = product['id'] as int;
      label = product['display_name'] as String;
      try {
        if (product['unsupported'] != false) throw const FormatException();
        if (product['to_weight'] == true) {
          unawaited(playScanFeedback());
          editing = true;
          try {
            if (!await widget.onWeightedProduct(product) || !mounted) return;
          } finally {
            editing = false;
          }
          final unit = (product['uom_id'] as List?)?.last ?? '';
          label =
              '$label · ${catalog.formatInput(register.cart[id].toString())} $unit';
        } else {
          catalog.quote({id: (register.cart[id] ?? 0) + 1}, DateTime.now());
          register.quantity(id, 1);
          unawaited(playScanFeedback());
          label = '$label ×${register.cart[id]}';
        }
      } on FormatException {
        label = '$label · ${context.tr('No disponible')}';
      }
    }
    showTopNotice(context, label);
  }

  Future<void> playScanFeedback() async {
    try {
      await const MethodChannel(
        'flupos/device',
      ).invokeMethod<void>('scanFeedback');
    } on MissingPluginException {
      await HapticFeedback.mediumImpact();
    } on PlatformException {
      await HapticFeedback.mediumImpact();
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
