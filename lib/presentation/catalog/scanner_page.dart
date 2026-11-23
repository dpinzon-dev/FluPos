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
  Timer? noticeTimer;
  String? notice;
  String? quantity;
  String? unitPrice;
  String? totalPrice;
  bool noticeError = false;

  void showResult(
    String label, {
    bool error = false,
    String? count,
    String? price,
    String? total,
  }) {
    noticeTimer?.cancel();
    setState(() {
      notice = label;
      noticeError = error;
      quantity = count;
      unitPrice = price;
      totalPrice = total;
    });
    noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => notice = null);
    });
  }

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
    var label = context
        .tr('Código sin producto: {code}')
        .replaceFirst('{code}', code);
    var failed = true;
    String? count;
    String? price;
    String? total;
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
          count =
              '${snapshot.formatInput(number(register.cart[id]).toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''))} $unit';
        } else {
          if (!register.addScannedProduct(product)) {
            throw const OdooError('No disponible');
          }
          unawaited(playScanFeedback());
          count =
              '×${snapshot.formatInput(number(register.cart[id]).toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''))}';
        }
        final quote = register
            .pricingCatalog(register.saleCatalog)
            .quote(
              {id: register.cart[id]!},
              DateTime.now(),
              manualPrices: register.activeOrder.manualPrices,
              discounts: register.activeOrder.discounts,
            );
        price = register.money(
          snapshot.priceWithTax(
            product,
            number(quote.lines.single['price_unit']),
          ),
        );
        total = register.money(quote.total);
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
      showResult(
        label,
        error: failed,
        count: failed ? null : count,
        price: failed ? null : price,
        total: failed ? null : total,
      );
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
    noticeTimer?.cancel();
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
                context.tr('Arrastra el marco para mover la zona de escaneo'),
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
                      onPanEnd: (_) => movingWindow = false,
                      onPanCancel: () => movingWindow = false,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        SizedBox(
          height: 160,
          child: notice == null
              ? const SizedBox.shrink()
              : Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: noticeError
                        ? const Color(0xFFB3261E)
                        : const Color(0xFF146C2E),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Semantics(
                    liveRegion: true,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                noticeError
                                    ? Icons.error_outline
                                    : Icons.check_circle_outline,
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
                              if (quantity != null)
                                Text(
                                  quantity!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                            ],
                          ),
                          if (unitPrice != null)
                            Text(
                              context
                                  .tr('Precio unitario · {amount}')
                                  .replaceFirst('{amount}', unitPrice!),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          if (totalPrice != null)
                            Text(
                              '${context.tr('Total')} · $totalPrice',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.shopping_basket_outlined),
                label: Text(context.tr('Volver al carrito')),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
