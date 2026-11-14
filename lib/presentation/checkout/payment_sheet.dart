import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flutter/material.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/checkout/payable_total.dart';

class PaymentSheet extends StatefulWidget {
  const PaymentSheet({
    super.key,
    required this.catalog,
    required this.quote,
    this.backspace = false,
    this.symbol = false,
  });
  final Catalog catalog;
  final Quote quote;
  final bool backspace;
  final bool symbol;

  @override
  State<PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<PaymentSheet> {
  PosRecord? selected;
  String? digits;

  void enter(String key, int decimals) {
    setState(() => digits = editNumber(digits ?? '', key, decimals));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final catalog = widget.catalog;
    final method = selected ?? catalog.methods.first;
    final due = catalog.payable(widget.quote, method);
    final cash = method['type'] == 'cash';
    final received = !cash || digits == null
        ? due
        : roundTo(double.tryParse(digits!) ?? 0, catalog.precision);
    final sufficient = received >= due;
    final rounding = roundTo(due - widget.quote.total, catalog.precision);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr('Cobrar'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: method['id'] as int,
              decoration: InputDecoration(
                labelText: context.tr('Método de pago'),
              ),
              items: [
                for (final m in catalog.methods)
                  DropdownMenuItem(
                    value: m['id'] as int,
                    child: Text(m['name'] as String),
                  ),
              ],
              onChanged: (id) => setState(() {
                selected = catalog.methods.firstWhere((m) => m['id'] == id);
                digits = null;
              }),
            ),
            const SizedBox(height: 8),
            PayableTotal(
              label: context.tr('Total a pagar'),
              amount: catalog.money(due, symbol: widget.symbol),
            ),
            if (rounding != 0)
              Text(
                '${context.tr('Redondeo')} ${catalog.money(rounding, symbol: widget.symbol)}',
              ),
            if (cash) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('Efectivo recibido')),
                subtitleTextStyle: theme.textTheme.headlineSmall,
                subtitle: Text(
                  digits == null
                      ? catalog.money(due, symbol: widget.symbol)
                      : "${catalog.currency} ${catalog.currencyFormat.format(digits!.isEmpty ? '0' : digits!)}",
                ),
                trailing: OutlinedButton(
                  onPressed: () {
                    digits ??= due.toStringAsFixed(catalog.inputDecimals);
                    enter(widget.backspace ? '⌫' : 'C', catalog.inputDecimals);
                  },
                  child: Text(widget.backspace ? '⌫' : 'C'),
                ),
              ),
              if (!sufficient)
                Text(
                  context
                      .tr('Faltan {amount}')
                      .replaceFirst('{amount}', catalog.money(due - received)),
                  style: TextStyle(color: colors.error),
                )
              else
                ListTile(
                  tileColor: colors.secondaryContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    context.tr('Cambio'),
                    style: TextStyle(color: colors.onSecondaryContainer),
                  ),
                  trailing: Text(
                    catalog.money(
                      roundTo(received - due, catalog.precision),
                      symbol: widget.symbol,
                    ),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              NumericKeypad(
                bottomKeys: catalog.currencyFormat.keypad(catalog.decimals),
                onKey: (key) => enter(
                  key == catalog.currencyFormat.decimalSeparator ? ',' : key,
                  catalog.inputDecimals,
                ),
              ),
            ],
            FilledButton(
              onPressed: sufficient
                  ? () => Navigator.pop(context, {
                      'method': method,
                      'received': received,
                    })
                  : null,
              child: Text(context.tr('Confirmar cobro')),
            ),
          ],
        ),
      ),
    );
  }
}
