import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/app_theme.dart';
import 'package:flu_pos/presentation/checkout/payable_total.dart';

class RefundPage extends StatefulWidget {
  const RefundPage({
    super.key,
    required this.catalog,
    required this.original,
    required this.money,
    required this.reference,
  });

  final Catalog catalog;
  final PosRecord original;
  final String Function(double) money;
  final String reference;

  @override
  State<RefundPage> createState() => _RefundPageState();
}

class _RefundPageState extends State<RefundPage> {
  late final lines = rows(widget.original['refund_lines']);
  final controllers = <int, TextEditingController>{};
  final quantities = <int, double>{};
  final invalid = <int>{};

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String quantityText(double quantity) =>
      quantity.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');

  void setQuantity(int id, double available, String text) {
    final quantity = double.tryParse(text.replaceAll(',', '.'));
    setState(() {
      if (quantity != null && quantity > 0 && quantity <= available) {
        quantities[id] = quantity;
      } else {
        quantities.remove(id);
      }
      if (text.isEmpty || (quantity != null && quantity <= available)) {
        invalid.remove(id);
      } else {
        invalid.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final valid = invalid.isEmpty && quantities.isNotEmpty;
    final amount = valid
        ? -catalog.payable(
            cashRefundQuote(catalog, widget.original, quantities),
            const {'type': 'cash'},
          )
        : 0.0;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Reembolsar en efectivo'))),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              itemCount: lines.length + 1,
              itemBuilder: (context, index) => index == 0
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        widget.reference,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    )
                  : field(lines[index - 1]),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PayableTotal(
                    label: context.tr('Total a devolver'),
                    amount: widget.money(amount),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: valid
                        ? () => Navigator.pop(context, {...quantities})
                        : null,
                    child: Text(context.tr('Registrar devolución')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget field(PosRecord line) {
    final id = line['id'] as int;
    final available = refundableQuantity(line);
    final controller = controllers.putIfAbsent(
      id,
      () => TextEditingController(text: '0'),
    );
    final selected = quantities[id] ?? 0.0;
    final entered =
        double.tryParse(controller.text.replaceAll(',', '.')) ?? selected;
    final product = line['full_product_name'] is String
        ? line['full_product_name'] as String
        : (line['product_id'] as List).last.toString();
    final uom = line['product_uom_id'];
    String displayQuantity(double quantity) =>
        '${widget.catalog.formatInput(quantityText(quantity))}${uom is List ? ' ${uom.last}' : ''}';
    void adjust(int delta) {
      final bounded = (entered + delta).clamp(0.0, available).toDouble();
      final text = quantityText(bounded);
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setQuantity(id, available, text);
    }

    return Card.outlined(
      key: ValueKey('refund-line-$id'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(product, style: Theme.of(context).textTheme.titleMedium),
            Text(
              '${context.tr('Cantidad original')} · ${displayQuantity(number(line['qty']))}',
            ),
            Text(
              '${context.tr('Disponible para devolver')} · ${displayQuantity(available)}',
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton.filledTonal(
                  tooltip: context.tr('Quitar una unidad'),
                  style: IconButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: entered > 0 ? () => adjust(-1) : null,
                  icon: const Icon(Icons.remove),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: ValueKey(id),
                    controller: controller,
                    selectAllOnFocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (before, after) =>
                            RegExp(
                              r'^\d*(?:[.,]\d{0,6})?$',
                            ).hasMatch(after.text)
                            ? after
                            : before,
                      ),
                    ],
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: context.tr('Cantidad a devolver'),
                      errorMaxLines: 2,
                      errorText: invalid.contains(id)
                          ? context.tr(
                              'Ingresa una cantidad dentro del límite.',
                            )
                          : null,
                    ),
                    onChanged: (text) => setQuantity(id, available, text),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: context.tr('Añadir una unidad'),
                  style: IconButton.styleFrom(
                    foregroundColor: appAccent(
                      context,
                      AppAccent.cash,
                    ).foreground,
                  ),
                  onPressed: entered < available ? () => adjust(1) : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
