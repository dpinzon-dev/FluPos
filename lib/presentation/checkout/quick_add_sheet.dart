import 'package:flutter/material.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/checkout/payable_total.dart';

class QuickAddSheet extends StatefulWidget {
  const QuickAddSheet({
    super.key,
    required this.catalog,
    required this.product,
    required this.leftHanded,
    required this.symbol,
  });

  final Catalog catalog;
  final PosRecord product;
  final bool leftHanded;
  final bool symbol;

  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet> {
  String priceDigits = '';
  String quantityDigits = '1';
  bool editingQuantity = false;
  bool replaceQuantity = true;

  void key(String input) => setState(() {
    if (editingQuantity) {
      quantityDigits = editNumber(
        replaceQuantity && input != '⌫' ? '' : quantityDigits,
        input,
        0,
      );
      replaceQuantity = false;
    } else {
      priceDigits = editNumber(
        priceDigits,
        input == widget.catalog.currencyFormat.decimalSeparator ? ',' : input,
        widget.catalog.decimals,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final price = double.tryParse(priceDigits) ?? 0;
    final quantity = int.tryParse(quantityDigits) ?? 0;
    final item = QuickSaleLine(widget.product['id'] as int, price, quantity);
    final total = price > 0 && quantity > 0
        ? catalog.quote({}, DateTime.now(), quickItems: [item]).total
        : 0.0;
    final keypad = Expanded(
      child: NumericKeypad(
        bottomKeys: editingQuantity
            ? const ['0', '00', '000']
            : catalog.currencyFormat.keypad(catalog.decimals),
        onKey: key,
      ),
    );
    final actions = Column(
      children: [
        IconButton.filledTonal(
          tooltip: context.tr('Borrar un dígito'),
          onPressed: () => key('⌫'),
          icon: const Icon(Icons.backspace_outlined),
        ),
        const SizedBox(height: 8),
        IconButton.filledTonal(
          isSelected: editingQuantity,
          tooltip: context.tr('Cantidad'),
          onPressed: () => setState(() {
            editingQuantity = !editingQuantity;
            replaceQuantity = true;
          }),
          icon: const Text('×', style: TextStyle(fontSize: 24)),
        ),
        const SizedBox(height: 8),
        IconButton.filled(
          tooltip: context.tr('Agregar al carrito'),
          onPressed: price > 0 && quantity > 0
              ? () => Navigator.pop(context, item)
              : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.product['display_name'] as String,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            PayableTotal(
              label: context.tr('Total a pagar'),
              amount: catalog.money(total, symbol: widget.symbol),
            ),
            ListTile(
              selected: !editingQuantity,
              title: Text(context.tr('Precio unitario')),
              trailing: Text(
                catalog.currencyFormat.format(
                  priceDigits.isEmpty ? '0' : priceDigits,
                ),
              ),
              onTap: () => setState(() => editingQuantity = false),
            ),
            ListTile(
              selected: editingQuantity,
              title: Text(context.tr('Cantidad')),
              trailing: Text(
                '× ${quantityDigits.isEmpty ? '0' : quantityDigits}',
              ),
              onTap: () => setState(() => editingQuantity = true),
            ),
            Row(
              children: widget.leftHanded
                  ? [actions, keypad]
                  : [keypad, actions],
            ),
          ],
        ),
      ),
    );
  }
}
