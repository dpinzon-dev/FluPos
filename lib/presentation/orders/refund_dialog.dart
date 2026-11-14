import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';

class RefundDialog extends StatefulWidget {
  const RefundDialog({
    super.key,
    required this.catalog,
    required this.original,
    required this.money,
  });

  final Catalog catalog;
  final PosRecord original;
  final String Function(double) money;

  @override
  State<RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<RefundDialog> {
  final quantities = <int, double>{};
  final invalid = <int>{};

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
    return AlertDialog(
      scrollable: true,
      title: Text(context.tr('Reembolsar en efectivo')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.tr(
              'Indica la cantidad de cada producto que quieres devolver.',
            ),
          ),
          for (final line in rows(widget.original['refund_lines'])) field(line),
          const SizedBox(height: 16),
          Text(
            '${context.tr('Total a devolver')} · ${widget.money(amount)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Cancelar')),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(context, {...quantities})
              : null,
          child: Text(context.tr('Registrar devolución')),
        ),
      ],
    );
  }

  Widget field(PosRecord line) {
    final id = line['id'] as int;
    final available = refundableQuantity(line);
    final quantity = widget.catalog.formatInput(
      available.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
    );
    final product = line['full_product_name'] is String
        ? line['full_product_name'] as String
        : (line['product_id'] as List).last.toString();
    final uom = line['product_uom_id'];
    final unit = uom is List ? uom.last : '';
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: TextField(
        key: ValueKey(id),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          TextInputFormatter.withFunction(
            (before, after) =>
                RegExp(r'^\d*(?:[.,]\d{0,6})?$').hasMatch(after.text)
                ? after
                : before,
          ),
        ],
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          labelText: '$product · ${widget.money(number(line['price_unit']))}',
          hintText: '0',
          helperText:
              '${context.tr('Disponible para devolver')} · $quantity $unit',
          helperMaxLines: 2,
          errorText: invalid.contains(id)
              ? context.tr('Ingresa una cantidad dentro del límite.')
              : null,
        ),
        onChanged: (text) => setState(() {
          final qty = double.tryParse(text.replaceAll(',', '.'));
          if (qty != null && qty > 0 && qty <= available) {
            quantities[id] = qty;
            invalid.remove(id);
          } else {
            quantities.remove(id);
            if (text.isEmpty || qty == 0) {
              invalid.remove(id);
            } else {
              invalid.add(id);
            }
          }
        }),
      ),
    );
  }
}
