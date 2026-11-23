import 'package:flutter/material.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/app_theme.dart';
import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flu_pos/presentation/checkout/payable_total.dart';

class PaymentPage extends StatefulWidget {
  const PaymentPage({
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
  State<PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends State<PaymentPage> {
  late final List<PaymentPart> payments = [
    (
      method: widget.catalog.methods.first,
      amount: widget.catalog.payable(
        widget.quote,
        widget.catalog.methods.first,
      ),
    ),
  ];
  int selected = 0;
  String? digits;
  Catalog get catalog => widget.catalog;
  String money(num value) => catalog.money(value, symbol: widget.symbol);

  AccentColors methodColors(BuildContext context, PosRecord method) =>
      appAccent(
        context,
        method['type'] == 'cash' ? AppAccent.cash : AppAccent.bank,
      );

  bool available(PosRecord method, {int? replacing}) => !payments.indexed.any(
    (entry) =>
        entry.$1 != replacing &&
        (entry.$2.method['id'] == method['id'] ||
            (method['type'] == 'cash' && entry.$2.method['type'] == 'cash')),
  );

  double defaultAmount(PosRecord method, {int? replacing}) {
    final others = [
      for (var index = 0; index < payments.length; index++)
        if (index != replacing) payments[index],
    ];
    final summary = PaymentSummary(catalog, widget.quote, [
      ...others,
      (method: method, amount: 0),
    ]);
    final total = catalog.data['cash_only'] == true && method['type'] != 'cash'
        ? widget.quote.total
        : summary.due;
    final remainder = total - others.fold(0.0, (sum, p) => sum + p.amount);
    return roundTo(remainder > 0 ? remainder : 0, catalog.precision);
  }

  void enter(String key) => setState(() {
    digits = editNumber(
      digits ?? '',
      key == catalog.currencyFormat.decimalSeparator ? ',' : key,
      catalog.inputDecimals,
    );
    payments[selected] = (
      method: payments[selected].method,
      amount: roundTo(double.tryParse(digits!) ?? 0, catalog.precision),
    );
  });

  Future<void> addPayment() async {
    final method = await showDialog<PosRecord>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(dialog.tr('Agregar método de pago')),
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          for (final method in catalog.methods.where((m) => available(m)))
            Card.outlined(
              margin: const EdgeInsets.only(bottom: 10),
              clipBehavior: Clip.antiAlias,
              color: methodColors(dialog, method).background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: methodColors(dialog, method).border),
              ),
              child: ListTile(
                iconColor: methodColors(dialog, method).foreground,
                textColor: methodColors(dialog, method).foreground,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: Icon(
                  method['type'] == 'cash'
                      ? Icons.payments_outlined
                      : Icons.account_balance_outlined,
                ),
                title: Text(method['name'] as String),
                trailing: const Icon(Icons.add_circle_outline),
                onTap: () => Navigator.pop(dialog, method),
              ),
            ),
        ],
      ),
    );
    if (!mounted || method == null) return;
    setState(() {
      final amount = defaultAmount(method);
      payments.add((method: method, amount: amount));
      selected = payments.length - 1;
      digits = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = PaymentSummary(catalog, widget.quote, payments);
    final active = payments[selected];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Pago'))),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  PayableTotal(
                    label: context.tr('Total a pagar'),
                    amount: money(summary.due),
                  ),
                  if (summary.adjustment != 0)
                    Text(
                      '${context.tr('Redondeo')} ${money(summary.adjustment)}',
                    ),
                  const SizedBox(height: 12),
                  for (var index = 0; index < payments.length; index++)
                    Card.outlined(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: index == selected
                          ? methodColors(
                              context,
                              payments[index].method,
                            ).background
                          : null,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: methodColors(
                            context,
                            payments[index].method,
                          ).border,
                          width: index == selected ? 2 : 1,
                        ),
                      ),
                      child: ListTile(
                        key: ValueKey('payment-$index'),
                        selected: index == selected,
                        selectedColor: methodColors(
                          context,
                          payments[index].method,
                        ).foreground,
                        leading: Icon(
                          payments[index].method['type'] == 'cash'
                              ? Icons.payments_outlined
                              : Icons.account_balance_outlined,
                          color: methodColors(
                            context,
                            payments[index].method,
                          ).foreground,
                        ),
                        title: Text(payments[index].method['name'] as String),
                        subtitle: Text(money(payments[index].amount)),
                        onTap: () => setState(() {
                          selected = index;
                          digits = null;
                        }),
                        trailing: payments.length > 1
                            ? IconButton(
                                tooltip: context.tr('Quitar pago'),
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  payments.removeAt(index);
                                  selected = 0;
                                  digits = null;
                                }),
                              )
                            : null,
                      ),
                    ),
                  if (catalog.methods.any((method) => available(method)))
                    TextButton.icon(
                      onPressed: addPayment,
                      icon: const Icon(Icons.add),
                      label: Text(context.tr('Agregar método de pago')),
                    ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    key: ValueKey((selected, active.method['id'])),
                    initialValue: active.method['id'] as int,
                    decoration: InputDecoration(
                      labelText: context.tr('Método de pago'),
                    ),
                    items: [
                      for (final method in catalog.methods)
                        DropdownMenuItem(
                          value: method['id'] as int,
                          enabled: available(method, replacing: selected),
                          child: Text(method['name'] as String),
                        ),
                    ],
                    onChanged: (id) {
                      final method = catalog.methods.firstWhere(
                        (m) => m['id'] == id,
                      );
                      setState(() {
                        payments[selected] = (
                          method: method,
                          amount: defaultAmount(method, replacing: selected),
                        );
                        digits = null;
                      });
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      context.tr(
                        active.method['type'] == 'cash'
                            ? 'Efectivo recibido'
                            : 'Importe del pago',
                      ),
                    ),
                    subtitle: Text(
                      digits == null
                          ? money(active.amount)
                          : '${catalog.currency} ${catalog.currencyFormat.format(digits!.isEmpty ? '0' : digits!)}',
                      style: theme.textTheme.headlineSmall,
                    ),
                    trailing: OutlinedButton(
                      onPressed: () {
                        digits ??= active.amount.toStringAsFixed(
                          catalog.inputDecimals,
                        );
                        enter(widget.backspace ? '⌫' : 'C');
                      },
                      child: Text(widget.backspace ? '⌫' : 'C'),
                    ),
                  ),
                  if (summary.remaining > 0)
                    Text(
                      context
                          .tr('Faltan {amount}')
                          .replaceFirst('{amount}', money(summary.remaining)),
                      style: TextStyle(color: theme.colorScheme.error),
                    )
                  else if (!summary.valid)
                    Text(
                      context.tr('Revisa los importes de los pagos.'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (payments.any((p) => p.method['type'] == 'cash'))
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFE9A3),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${context.tr('Cambio')} · ${money(summary.change)}',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: const Color(0xFF503B00),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  NumericKeypad(
                    bottomKeys: catalog.currencyFormat.keypad(catalog.decimals),
                    onKey: enter,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: summary.valid
                      ? () => Navigator.pop(
                          context,
                          List<PaymentPart>.of(payments),
                        )
                      : null,
                  child: Text(context.tr('Confirmar cobro')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
