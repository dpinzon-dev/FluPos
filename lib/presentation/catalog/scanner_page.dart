import 'package:flu_pos/domain/pos.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/app_language.dart';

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
  Timer? hide;
  String? lastCode;
  DateTime? lastSeen;
  String? notice;
  bool accepted = false;

  bool editing = false;

  Future<void> scan(BarcodeCapture capture) async {
    if (editing) return;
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
    var success = false;
    if (product != null) {
      final id = product['id'] as int;
      label = product['display_name'] as String;
      try {
        if (product['unsupported'] != false) throw const FormatException();
        if (product['to_weight'] == true) {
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
          label = '$label ×${register.cart[id]}';
        }
        success = true;
        unawaited(
          const MethodChannel('flupos/device').invokeMethod<void>('beep'),
        );
      } on FormatException {
        label = '$label · ${context.tr('No disponible')}';
      }
    }
    hide?.cancel();
    setState(() {
      notice = label;
      accepted = success;
    });
    hide = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => notice = null);
    });
  }

  @override
  void dispose() {
    hide?.cancel();
    unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Escanear código'))),
    body: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: camera,
          onDetect: scan,
          errorBuilder: (context, _) => Center(
            child: Text(
              context.tr(
                'No se pudo usar la cámara. Revisa el permiso de Android.',
              ),
            ),
          ),
        ),
        if (notice != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        accepted
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                      ),
                      const SizedBox(width: 8),
                      Flexible(child: Text(notice!)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
