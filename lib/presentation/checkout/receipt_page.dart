import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/app_theme.dart';
import 'package:flu_pos/presentation/top_notice.dart';

import 'package:flu_pos/presentation/settings/printer_settings.dart';

class ReceiptPage extends StatefulWidget {
  const ReceiptPage({
    super.key,
    required this.catalog,
    required this.order,
    this.reference,
    this.confirmation = false,
    this.cashPayment = false,
    this.onNewOrder,
    this.symbol = false,
    this.preparePrint,
    this.printer = const {},
  });
  final Catalog catalog;
  final PosRecord order;
  final String? reference;
  final bool confirmation;
  final bool cashPayment;
  final VoidCallback? onNewOrder;
  final bool symbol;

  final Future<PosRecord> Function(PosRecord)? preparePrint;
  final PosRecord printer;

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

class _ReceiptPageState extends State<ReceiptPage> {
  PosRecord? updatedOrder;
  bool printing = false;
  Catalog get catalog => widget.catalog;
  PosRecord get order => updatedOrder ?? widget.order;
  String? get reference => widget.reference;
  bool get confirmation => widget.confirmation;
  bool get cashPayment => widget.cashPayment;
  bool get symbol => widget.symbol;
  VoidCallback? get onNewOrder => widget.onNewOrder;
  String money(num value) => catalog.money(value, symbol: symbol);

  PosRecord get company => catalog.data['receipt_company'] as PosRecord? ?? {};

  PosRecord? get customer {
    final receiptCustomer = order['receipt_customer'];
    final snapshot = receiptCustomer is PosRecord ? receiptCustomer : null;
    final partner = order['partner_id'];
    final id =
        (partner is int ? partner : relation(partner)) ?? snapshot?['id'];
    if (id == null) return snapshot;
    final cached =
        rows(
          catalog.data['customers'] ?? [],
        ).where((row) => row['id'] == id).firstOrNull ??
        (partner is List ? {'name': partner.last} : null);
    if (snapshot == null) return cached;
    if (cached == null) return snapshot;

    final savedNumber = documentNumber(snapshot);
    return {
      ...cached,
      ...snapshot,
      'name': textValue(snapshot['name']) ?? cached['name'],
      if (savedNumber == null) 'vat': cached['vat'],
      'l10n_latam_identification_type_id': savedNumber == null
          ? cached['l10n_latam_identification_type_id']
          : documentType(snapshot) != null
          ? snapshot['l10n_latam_identification_type_id']
          : savedNumber == documentNumber(cached)
          ? cached['l10n_latam_identification_type_id']
          : null,
    };
  }

  String? textValue(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  String? documentNumber(PosRecord contact) {
    final value = contact['vat'];
    return value is int ? value.toString() : textValue(value);
  }

  String? documentType(PosRecord contact) {
    final type = contact['l10n_latam_identification_type_id'];
    return type is List && type.length > 1 ? textValue(type[1]) : null;
  }

  String? customerDocument(BuildContext context, PosRecord contact) {
    final number = documentNumber(contact);
    if (number == null) return null;
    final type = documentType(contact);
    final label = switch (type?.toLowerCase()) {
      'cédula de ciudadanía' || 'cedula de ciudadania' => 'CC',
      'tarjeta de identidad' => 'TI',
      'cédula de extranjería' || 'cedula de extranjeria' => 'CE',
      _ => type ?? context.tr('Documento de identidad'),
    };
    return '$label: $number';
  }

  List<String> contactText(Iterable<Object?> values) =>
      values.map(textValue).whereType<String>().toList();

  List<String> address(PosRecord contact) {
    final formatted = textValue(contact['pos_contact_address']);
    if (formatted != null) return contactText(formatted.split('\n'));
    final state = contact['state_id'];
    return [
      ...contactText([contact['street'], contact['street2']]),
      contactText([
        contact['city'],
        if (state is List && state.isNotEmpty) state.last,
        contact['zip'],
      ]).join(', '),
    ].where((line) => line.isNotEmpty).toList();
  }

  String? taxId(BuildContext context, PosRecord contact) {
    final value = textValue(contact['vat']);
    if (value == null) return null;
    final label =
        textValue(company['vat_label']) ??
        (company['country_code'] == 'CO' || catalog.currency == 'COP'
            ? 'NIT'
            : context.tr('Identificación fiscal'));
    return '$label: $value';
  }

  String? get logo {
    final value = company['logo_web'];
    return value is String && RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(value)
        ? value
        : null;
  }

  Uint8List? get logoBytes {
    final encoded = logo;
    if (encoded == null) return null;
    try {
      return base64Decode(encoded);
    } on FormatException {
      return null;
    }
  }

  List<String> receiptHeading(BuildContext context) {
    final cashier = order['user_id'];
    final cashierName = textValue(
      cashier is List ? cashier.last : order['receipt_cashier'],
    );
    final client = customer;
    final clientName = client == null
        ? ''
        : contactText([client['parent_name'], client['name']]).join(', ');
    return [
      'Ticket $receiptNumber',
      receiptDate(context),
      ...contactText([catalog.data['receipt_header']]),
      if (cashierName != null) '${context.tr('Atendido por')} $cashierName',
      if (client != null) ...[
        if (clientName.isNotEmpty) '${context.tr('Cliente')}: $clientName',
        ...address(client),
        ...contactText([
          customerDocument(context, client),
          client['phone'],
          client['email'],
        ]),
      ],
    ];
  }

  List<String> receiptFooter(BuildContext context) => [
    ...contactText([
      catalog.data['receipt_footer'],
      order['receipt_remote_name'] ?? reference,
      catalog.data['name'] == companyName ? null : catalog.data['name'],
    ]).where((line) => line != receiptNumber),
    ...address(company),
    ...contactText([
      taxId(context, company),
      company['phone'],
      company['email'],
      company['website'],
    ]),
  ];

  List<List<String>> items(BuildContext context) => [
    for (final command in order['lines'] as List)
      [
        catalog.formatQuantity(
          number(command[2]['qty']),
          product: catalog.products
              .where(
                (product) =>
                    product['id'] == relation(command[2]['product_id']) ||
                    product['id'] == command[2]['product_id'],
              )
              .firstOrNull,
        ),
        command[2]['full_product_name'] as String,
        money(number(command[2]['price_subtotal_incl'])),
        if (command[2]['price_unit'] is num)
          '${money(number(command[2]['price_unit']))} / ${lineUnit(context, command[2] as PosRecord)}${discountText(context, command[2] as PosRecord)}'
        else
          '',
      ],
  ];

  String discountText(BuildContext context, PosRecord line) {
    final discount = number(line['discount']);
    if (discount <= 0) return '';
    final value = catalog.formatInput(
      discount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), ''),
    );
    return ' · ${context.tr('Descuento')} $value%';
  }

  String lineUnit(BuildContext context, PosRecord line) {
    final unit =
        line['product_uom_id'] ??
        (order['receipt_product_units']
            as PosRecord?)?['${line['product_id']}'] ??
        catalog.products
            .where((product) => product['id'] == line['product_id'])
            .firstOrNull?['uom_id'];
    return unit is List && unit.isNotEmpty
        ? unit.last.toString()
        : context.tr('Unidad');
  }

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
      : order['receipt_remote_name'] as String? ??
            reference ??
            order['receipt_local_code'] as String? ??
            (order['uuid'] as String);

  String receiptDate(BuildContext context) {
    final date = DateTime.tryParse("${order['date_order']}Z")?.toLocal();
    if (date == null) return order['date_order'] as String;
    final locale = MaterialLocalizations.of(context);
    final time = TimeOfDay.fromDateTime(date);
    final format = catalog.data['receipt_time_format'];
    final String hour;
    if (format is String && (format.contains('%I') || format.contains('%p'))) {
      final minute = date.minute.toString().padLeft(2, '0');
      final period = date.hour < 12
          ? locale.anteMeridiemAbbreviation
          : locale.postMeridiemAbbreviation;
      hour =
          '${time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod}:$minute $period';
    } else {
      hour = locale.formatTimeOfDay(
        time,
        alwaysUse24HourFormat: format is String && format.contains('%H'),
      );
    }
    return '${locale.formatShortDate(date)} $hour';
  }

  String get companyName =>
      company['name'] as String? ?? catalog.data['name'] as String;

  String printHtml(BuildContext context) {
    const escape = HtmlEscape();
    String e(String value) => escape.convert(value);
    final encodedLogo = logo;
    final logoHtml = encodedLogo == null
        ? ''
        : '<img src="data:image/png;base64,$encodedLogo" alt="">';
    String paragraphs(List<String> lines) =>
        lines.map((line) => '<p>${e(line)}</p>').join();
    final itemRows = items(context)
        .map(
          (item) =>
              '<tr><td class="qty">${e(item[0])}</td>'
              '<td>${e(item[1])}<small>${e(item[3])}</small></td>'
              '<td class="amount">${e(item[2])}</td></tr>',
        )
        .join();
    final totalRows = totals(context)
        .map(
          (row) =>
              '<tr${row[0] == context.tr('Total a pagar') ? ' class="total"' : ''}>'
              '<td colspan="2">${e(row[0])}</td><td class="amount">${e(row[1])}</td></tr>',
        )
        .join();
    final language = Localizations.localeOf(context).languageCode;
    return '''
<!doctype html><html lang="$language"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<style>
body{font:12px/1.35 sans-serif;color:#000;margin:0}
.ticket{box-sizing:border-box;max-width:72mm;margin:auto;padding:3mm}
header,footer{text-align:center}header,tbody.items{border-bottom:1px dashed #000}
header{padding-bottom:2mm}img{display:block;margin:0 auto;max-width:70%;max-height:27mm}
h1{font-size:16px;margin:1.5mm 0}.reference{font-size:13px;font-weight:bold}
p{margin:.7mm 0;white-space:pre-line;overflow-wrap:anywhere}
table{width:100%;border-collapse:collapse}td{vertical-align:top;padding:1.2mm 0;overflow-wrap:anywhere}
.qty{width:13%;font-weight:bold;padding-right:2mm}
.amount{text-align:right;padding-left:2mm;font-variant-numeric:tabular-nums}
.items .amount{font-weight:bold}.total td{font-weight:bold;font-size:15px}
.total .amount{font-size:17px}
small{display:block;margin-top:.6mm;font-size:10px}small:empty{display:none}
footer{border-top:1px dashed #000;margin-top:2mm;padding-top:1.5mm;font-size:10px}
tr{break-inside:avoid}
</style>
<main class="ticket"><header>$logoHtml<h1>${e(companyName)}</h1>
<p class="reference">${e(receiptHeading(context).first)}</p>
${paragraphs(receiptHeading(context).skip(1).toList())}
</header><table><tbody class="items">$itemRows</tbody><tbody class="totals">$totalRows</tbody></table>
<footer>${paragraphs(receiptFooter(context))}</footer></main></html>''';
  }

  Future<void> printReceipt(BuildContext context) async {
    if (printing) return;
    setState(() => printing = true);
    final before = order;
    try {
      PosRecord? fresh;
      try {
        fresh = await widget.preparePrint
            ?.call(before)
            .timeout(const Duration(seconds: 1), onTimeout: () => before);
      } on Exception {
        fresh = before;
      }
      if (!context.mounted) return;
      if (fresh != null) setState(() => updatedOrder = fresh);
      const channel = MethodChannel('flupos/device');
      final printer = widget.printer;
      if (printer['direct'] == true) {
        await channel.invokeMethod<void>('printDirect', {
          'address': printer['address'],
          'width': printer['dots'] ?? printerWidths[printer['paper'] ?? 58],
          'lines': directLines(context),
          if (printsBluetoothLogo(printer)) 'logo': logoBytes,
        });
        if (context.mounted) {
          showTopNotice(context, context.tr('Recibo enviado a la impresora.'));
        }
      } else {
        await channel.invokeMethod<void>('print', {'html': printHtml(context)});
      }
    } on PlatformException catch (error) {
      if (context.mounted) {
        showTopNotice(
          context,
          widget.printer['direct'] == true
              ? printerError(context, error)
              : context.tr('No se pudo abrir la impresión de Android.'),
        );
      }
    } on MissingPluginException {
      if (context.mounted) {
        showTopNotice(context, context.tr(printerComponentUnavailable));
      }
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  List<PosRecord> directLines(BuildContext context) => [
    {'text': companyName, 'center': true, 'bold': true, 'size': 'heading'},
    {'text': receiptHeading(context).first, 'center': true, 'bold': true},
    for (final line in receiptHeading(context).skip(1))
      {'text': line, 'center': true, 'size': 'small'},
    {'rule': true},
    for (final item in items(context)) ...[
      {'qty': item[0], 'text': item[1], 'right': item[2], 'amount_bold': true},
      if (item[3].isNotEmpty)
        {'text': item[3], 'indent': true, 'size': 'small'},
    ],
    {'rule': true},
    for (final row in totals(context))
      {
        'text': row[0],
        'right': row[1],
        if (row[0] == context.tr('Total a pagar')) ...{
          'bold': true,
          'size': 'total',
        },
      },
    if (receiptFooter(context).isNotEmpty) {'rule': true},
    for (final line in receiptFooter(context))
      {'text': line, 'center': true, 'size': 'small'},
  ];
  Widget receiptActions(BuildContext context) {
    final buttonStyle = FilledButton.styleFrom(
      minimumSize: const Size(0, 76),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      iconSize: 28,
    );
    final printButton = FilledButton.icon(
      style: buttonStyle,
      onPressed: printing ? null : () => printReceipt(context),
      icon: const Icon(Icons.print_outlined),
      label: Text(context.tr('Imprimir recibo'), textAlign: TextAlign.center),
    );
    final newOrder = onNewOrder;
    if (newOrder == null) return printButton;
    return Row(
      children: [
        Expanded(child: printButton),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            style: buttonStyle.copyWith(
              backgroundColor: const WidgetStatePropertyAll(Color(0xFF2455A4)),
              foregroundColor: const WidgetStatePropertyAll(Colors.white),
            ),
            onPressed: () {
              Navigator.pop(context);
              newOrder();
            },
            icon: const Icon(Icons.add_shopping_cart_outlined),
            label: Text(context.tr('Nueva orden'), textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.tr(confirmation ? 'Pago confirmado' : 'Recibo')),
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (confirmation) ...[
          Icon(
            Icons.check_circle_outline,
            size: 64,
            color: appAccent(context, AppAccent.cash).foreground,
          ),
          Text(
            context.tr('Venta guardada'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            '${context.tr('Total a pagar')}: '
            '${totals(context).firstWhere((row) => row.first == context.tr('Total a pagar')).last}',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '${context.tr(cashPayment && rows(order['receipt_payments'] ?? []).length <= 1 ? 'Efectivo recibido' : 'Recibido')}: '
            '${money(number(order['amount_paid']) + number(order['amount_return']))}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (cashPayment || number(order['amount_return']) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: _ChangeBanner(
                amount: money(number(order['amount_return'])),
              ),
            ),
          const SizedBox(height: 12),
          receiptActions(context),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (logoBytes case final bytes?)
                  Center(
                    child: Image.memory(
                      bytes,
                      height: 88,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                Center(
                  child: Text(
                    companyName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Center(
                  child: Text(
                    receiptHeading(context).first,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final line in receiptHeading(context).skip(1))
                  Center(child: Text(line, textAlign: TextAlign.center)),
                const Divider(height: 24),
                for (final item in items(context))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text(
                      item[0],
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    title: Text(item[1]),
                    subtitle: item[3].isEmpty ? null : Text(item[3]),
                    trailing: Text(
                      item[2],
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                const Divider(),
                for (final total in totals(context))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(total[0]),
                    trailing: Text(
                      total[1],
                      style: total[0] == context.tr('Total a pagar')
                          ? Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            )
                          : null,
                    ),
                  ),
                if (receiptFooter(context).isNotEmpty) const Divider(),
                for (final line in receiptFooter(context))
                  Center(child: Text(line, textAlign: TextAlign.center)),
              ],
            ),
          ),
        ),
        if (!confirmation) ...[
          const SizedBox(height: 16),
          receiptActions(context),
        ],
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
