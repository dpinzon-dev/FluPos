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
        widget.catalog.inputDecimals,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final price = double.tryParse(priceDigits) ?? 0;
    final formattedPrice = catalog.currencyFormat.format(
      priceDigits.isEmpty ? '0' : priceDigits,
    );
    final quantity = int.tryParse(quantityDigits) ?? 0;
    final item = QuickSaleLine(widget.product['id'] as int, price, quantity);
    final total = price > 0 && quantity > 0
        ? catalog.quote({}, DateTime.now(), quickItems: [item]).total
        : 0.0;
    final theme = Theme.of(context);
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
        sideButton(
          height: NumericKeypad.keyHeight,
          tooltip: context.tr('Borrar un dígito'),
          onPressed: () => key('⌫'),
          icon: const Icon(Icons.backspace_outlined),
        ),
        const SizedBox(height: 8),
        sideButton(
          height: NumericKeypad.keyHeight,
          emphasized: editingQuantity,
          tooltip: context.tr('Cantidad'),
          onPressed: () => setState(() {
            editingQuantity = !editingQuantity;
            replaceQuantity = true;
          }),
          icon: const Text('×', style: TextStyle(fontSize: 24)),
        ),
        const SizedBox(height: 8),
        sideButton(
          height: 2 * NumericKeypad.keyHeight + 8,
          emphasized: true,
          tooltip: context.tr('Agregar al carrito'),
          onPressed: price > 0 && quantity > 0
              ? () => Navigator.pop(context, item)
              : null,
          icon: const Icon(Icons.add_rounded, size: 32),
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
            const SizedBox(height: 8),
            Row(
              children: [
                if (widget.leftHanded) clearButton(),
                Expanded(
                  child: ListTile(
                    dense: true,
                    selected: !editingQuantity,
                    titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    title: Text(
                      formattedPrice,
                      semanticsLabel:
                          '${context.tr('Precio unitario')}: $formattedPrice',
                    ),
                    onTap: () => setState(() => editingQuantity = false),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => editingQuantity = true),
                  child: Text(
                    '×${quantityDigits.isEmpty ? '0' : quantityDigits}',
                  ),
                ),
                if (!widget.leftHanded) clearButton(),
              ],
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

  Widget clearButton() => IconButton.filledTonal(
    tooltip: context.tr(
      editingQuantity ? 'Borrar la cantidad' : 'Borrar todo el precio',
    ),
    onPressed: () => setState(() {
      if (editingQuantity) {
        quantityDigits = '';
        replaceQuantity = false;
      } else {
        priceDigits = '';
      }
    }),
    icon: const Text('C', style: TextStyle(fontWeight: FontWeight.bold)),
  );

  Widget sideButton({
    required double height,
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget icon,
    bool emphasized = false,
  }) {
    final style = IconButton.styleFrom(
      fixedSize: Size(56, height),
      visualDensity: VisualDensity.standard,
      shape: NumericKeypad.keyShape,
    );
    return emphasized
        ? IconButton.filled(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: icon,
            style: style,
          )
        : IconButton.filledTonal(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: icon,
            style: style,
          );
  }
}
