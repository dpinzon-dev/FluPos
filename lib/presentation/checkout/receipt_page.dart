import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';

class ReceiptPage extends StatelessWidget {
  const ReceiptPage({
    super.key,
    required this.catalog,
    required this.order,
    this.reference,
    this.confirmation = false,
    this.cashPayment = false,
    this.onNewOrder,
    this.symbol = false,
  });
  final Catalog catalog;
  final PosRecord order;
  final String? reference;
  final bool confirmation;
  final bool cashPayment;
  final VoidCallback? onNewOrder;
  final bool symbol;

  String money(num value) => catalog.money(value, symbol: symbol);

  PosRecord get company => catalog.data['receipt_company'] as PosRecord? ?? {};

  List<List<String>> items(BuildContext context) => [
    for (final command in order['lines'] as List)
      [
        catalog.formatInput(
          command[2]['qty'].toString().replaceFirst(RegExp(r'\.0$'), ''),
        ),
        command[2]['full_product_name'] as String,
        money(number(command[2]['price_subtotal_incl'])),
        if (command[2]['price_unit'] is num)
          '${money(number(command[2]['price_unit']))} / ${context.tr('Unidad')}'
        else
          '',
      ],
  ];

  List<List<String>> totals(BuildContext context) {
    final paid = number(order['amount_paid']);
    final change = number(order['amount_return']);
    final before = number(
      order['receipt_before_rounding'] ?? order['amount_total'],
    );
    final rounding = order.containsKey('receipt_rounding')
        ? number(order['receipt_rounding'])
        : order['receipt_method'] is String || order['is_refund'] == true
        ? roundTo(paid - before, catalog.precision)
        : 0.0;
    return [
      if (rounding != 0) ...[
        [context.tr('Total antes del redondeo'), money(before)],
        [context.tr('Redondeo'), money(rounding)],
      ],
      [context.tr('Total a pagar'), money(before + rounding)],
      if (number(order['amount_tax']) != 0)
        [context.tr('Impuestos incluidos'), money(number(order['amount_tax']))],
      if (order['receipt_payments'] is List) ...[
        for (final payment in rows(order['receipt_payments']))
          if (payment['is_change'] != true)
            [
              relation(payment['payment_method_id']) == null
                  ? context.tr('Pago')
                  : (payment['payment_method_id'] as List).last.toString(),
              money(number(payment['amount']).abs()),
            ],
      ] else if (paid < 0)
        [context.tr('Reembolsado'), money(-paid)]
      else
        [
          order['receipt_method'] as String? ?? context.tr('Recibido'),
          money(paid + change),
        ],
      if (paid >= 0) [context.tr('Cambio'), money(change)],
    ];
  }

  String get receiptNumber => order['pos_reference'] is String
      ? order['pos_reference'] as String
      : reference ?? (order['uuid'] as String);

  String receiptDate(BuildContext context) {
    final date = DateTime.tryParse("${order['date_order']}Z")?.toLocal();
    if (date == null) return order['date_order'] as String;
    final locale = MaterialLocalizations.of(context);
    return '${locale.formatShortDate(date)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  String get companyName =>
      company['name'] as String? ?? catalog.data['name'] as String;

  String printHtml(BuildContext context) {
    const escape = HtmlEscape();
    String e(String value) => escape.convert(value);
    final logo = company['logo_web'];
    final logoHtml =
        logo is String && RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(logo)
        ? '<img src="data:image/png;base64,$logo" alt="">'
        : '';
    final cashier = relation(order['user_id']) == null
        ? null
        : (order['user_id'] as List)[1];
    final contact = [
      company['phone'],
      company['email'],
    ].whereType<String>().join(' · ');
    final itemRows = items(context)
        .map(
          (item) =>
              '<tr><td>${e(item[0])}</td><td>${e(item[1])}<small>${e(item[3])}</small></td><td>${e(item[2])}</td></tr>',
        )
        .join();
    final totalRows = totals(context)
        .map(
          (row) =>
              '<tr><td colspan="2">${e(row[0])}</td><td>${e(row[1])}</td></tr>',
        )
        .join();
    final language = Localizations.localeOf(context).languageCode;
    return '''
<!doctype html><html lang="$language"><meta charset="utf-8">
<style>
body{font:12px sans-serif;color:#111;margin:0}.ticket{max-width:72mm;margin:auto;padding:3mm}
header,footer{text-align:center}header{margin-bottom:6mm}img{max-width:42mm;max-height:16mm}
h2{font-size:15px;margin:2mm 0}p{margin:1mm 0}table{width:100%;border-collapse:collapse}
td{vertical-align:top;padding:1.4mm 0}td:first-child{padding-right:2mm}
td:last-child{text-align:right;white-space:nowrap;padding-left:2mm}
small{display:block;margin-top:1mm}tbody.totals{border-top:1px dashed #888}
.totals tr:first-child, .items td:last-child{font-weight:bold}footer{margin-top:5mm}
tr{break-inside:avoid}
</style>
<main class="ticket"><header>$logoHtml<h2>${e(companyName)}</h2>
<p>Ticket ${e(receiptNumber)}</p><p>${e(receiptDate(context))}</p>
${cashier is String ? '<p>${e(context.tr('Atendido por'))} ${e(cashier)}</p>' : ''}
</header><table><tbody class="items">$itemRows</tbody><tbody class="totals">$totalRows</tbody></table>
<footer>${reference == null || reference == receiptNumber ? '' : '<p>${e(reference!)}</p>'}
<p>${e(contact)}</p></footer></main></html>''';
  }

  Future<void> printReceipt(BuildContext context) async {
    try {
      await const MethodChannel(
        'flupos/device',
      ).invokeMethod<void>('print', {'html': printHtml(context)});
    } on PlatformException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr('No se pudo abrir la impresión de Android.'),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.tr(confirmation ? 'Pago confirmado' : 'Recibo')),
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (confirmation) const Icon(Icons.check_circle_outline, size: 64),
        if (confirmation)
          Text(
            context.tr('Venta guardada'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        if (confirmation && (cashPayment || number(order['amount_return']) > 0))
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _ChangeBanner(amount: money(number(order['amount_return']))),
          ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Text(
                    companyName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Center(child: Text('Ticket $receiptNumber')),
                Center(child: Text(receiptDate(context))),
                const SizedBox(height: 12),
                for (final item in items(context))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text(item[0]),
                    title: Text(item[1]),
                    subtitle: item[3].isEmpty ? null : Text(item[3]),
                    trailing: Text(item[2]),
                  ),
                const Divider(),
                for (final total in totals(context))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(total[0]),
                    trailing: Text(total[1]),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => printReceipt(context),
          icon: const Icon(Icons.print_outlined),
          label: Text(context.tr('Imprimir recibo')),
        ),
        if (onNewOrder != null)
          FilledButton.tonalIcon(
            onPressed: () {
              Navigator.pop(context);
              onNewOrder!();
            },
            icon: const Icon(Icons.add_shopping_cart_outlined),
            label: Text(context.tr('Nueva orden')),
          ),
      ],
    ),
  );
}

class _ChangeBanner extends StatelessWidget {
  const _ChangeBanner({required this.amount});

  final String amount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primary,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        child: Column(
          children: [
            Text(
              context.tr('Cambio a entregar'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.onPrimary,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                amount,
                style: theme.textTheme.displayMedium?.copyWith(
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
