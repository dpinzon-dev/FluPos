import 'currency_format.dart';

typedef PosRecord = Map<String, dynamic>;

int? relation(Object? value) => value is List ? value.first as int : null;
List<int> ids(Object? value) => (value as List).cast<int>();
double number(Object? value) => value is num ? value.toDouble() : 0;
// Odoo 19 exposes Product Unit precision through uom.rounding.
int quantityDecimalPlaces(num? step) {
  if (step == null || !step.isFinite || step <= 0) return 6;
  final decimal = step.toStringAsFixed(12).replaceFirst(RegExp(r'0+$'), '');
  return decimal.split('.').last.length;
}

String quantityText(num value, {num? step}) {
  final fixed = value.toStringAsFixed(quantityDecimalPlaces(step));
  final text = fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
  return text == '-0' ? '0' : text;
}

double roundQuantity(double value, double step) =>
    double.parse(quantityText(roundTo(value, step), step: step));

List<PosRecord> rows(Object? value) => (value as List).cast<PosRecord>();
String odooDate(DateTime time) =>
    time.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ');

double roundTo(double value, double step, [String mode = 'HALF-UP']) {
  final units = value.abs() / step;
  return value.sign *
      step *
      switch (mode) {
        'UP' => (units - 1e-9).ceil(),
        'DOWN' => (units + 1e-9).floor(),
        _ => (units + 0.5 + 1e-9).floor(),
      };
}

class Catalog {
  Catalog(this.data);
  final PosRecord data;

  int get config => data['config'] as int;
  int get session => data['session'] as int;
  int get company => data['company'] as int;
  String get currency => data['currency'] as String;
  int get decimals => data['decimals'] as int;
  int get inputDecimals => currencyFormat.inputDecimals(decimals);
  double get precision => number(data['precision']);
  List<PosRecord> get products => rows(data['products']);
  List<PosRecord> get categories => rows(data['categories']);
  List<PosRecord> get customers => rows(data['customers']);
  List<PosRecord> get methods => rows(data['methods']);
  List<PosRecord> get pricelists => rows(data['pricelists'] ?? []);
  int? get pricelistId => data['pricelist'] as int?;

  Catalog withPricelist(int? id) =>
      id == pricelistId ? this : Catalog({...data, 'pricelist': id});
  Catalog withScannedProducts(Iterable<PosRecord> scanned) {
    if (scanned.isEmpty) return this;
    final visible = products;
    final visibleIds = {for (final product in visible) product['id']};
    return Catalog({
      ...data,
      'products': [
        ...visible,
        for (final product in scanned)
          if (!visibleIds.contains(product['id'])) product,
      ],
    });
  }

  CurrencyFormat get currencyFormat => CurrencyFormat.forCode(currency);
  String formatInput(String input) => const CurrencyFormat().format(input);

  String formatQuantity(num value, {PosRecord? product}) =>
      formatInput(quantityText(value, step: product?['uom_rounding'] as num?));

  String money(num value, {bool symbol = false}) {
    final mark = symbol ? data['symbol'] as String? ?? currency : currency;
    final displayedDecimals =
        currency == 'COP' && data['hide_cop_decimals'] == true ? 0 : decimals;
    final amount = currencyFormat.format(
      value.toStringAsFixed(displayedDecimals),
    );
    return symbol && data['symbol_position'] == 'after'
        ? '$amount $mark'
        : '$mark $amount';
  }

  double unitPrice(PosRecord product, num quantity, DateTime time) =>
      _unitPrice(product, quantity, time, pricelistId, {});

  double _unitPrice(
    PosRecord product,
    num quantity,
    DateTime time,
    int? list,
    Set<int?> visited,
  ) {
    if (!visited.add(list)) {
      throw const FormatException('Hay una referencia circular en la tarifa.');
    }
    final date = odooDate(time);
    final allRules = data['pricelist_rules'] as PosRecord?;
    final rules = allRules == null
        ? rows(data['rules'])
        : rows(allRules['$list'] ?? []);
    final rule = rules.where((r) {
      final variant = relation(r['product_id']);
      final template = relation(r['product_tmpl_id']);
      final category = relation(r['categ_id']);
      final start = r['date_start'];
      final end = r['date_end'];
      return (variant == null || variant == product['id']) &&
          (template == null ||
              template == relation(product['product_tmpl_id'])) &&
          (category == null ||
              ids(product['category_path'] ?? []).contains(category)) &&
          quantity >= number(r['min_quantity']) &&
          (start is! String || date.compareTo(start) >= 0) &&
          (end is! String || date.compareTo(end) <= 0);
    }).firstOrNull;
    final listPrice = number(product['lst_price']);
    if (rule == null) return listPrice;
    if (rule['compute_price'] == 'fixed') return number(rule['fixed_price']);
    final baseId = relation(rule['base_pricelist_id']);
    final base = switch (rule['base']) {
      'list_price' => listPrice,
      'standard_price' => number(product['standard_price']),
      'pricelist'
          when baseId != null && allRules?.containsKey('$baseId') == true =>
        _unitPrice(product, quantity, time, baseId, visited),
      _ => throw const FormatException(
        'La tarifa encadena otra lista de precios.',
      ),
    };
    if (rule['compute_price'] == 'percentage') {
      return base * (1 - number(rule['percent_price']) / 100);
    }
    if (rule['compute_price'] != 'formula') {
      throw const FormatException('Tipo de tarifa incompatible.');
    }
    // Odoo uses price_markup for cost-based formula rules.
    final discount =
        rule['base'] == 'standard_price' && rule.containsKey('price_markup')
        ? -number(rule['price_markup'])
        : number(rule['price_discount']);
    var price = base * (1 - discount / 100);
    final step = number(rule['price_round']);
    if (step > 0) price = roundTo(price, step);
    price += number(rule['price_surcharge']);
    final min = number(rule['price_min_margin']);
    final max = number(rule['price_max_margin']);
    if (min != 0 && price < base + min) price = base + min;
    if (max != 0 && price > base + max) price = base + max;
    return price;
  }

  Quote quote(
    Map<int, num> cart,
    DateTime time, {
    List<QuickSaleLine> quickItems = const [],
    Map<int, double> manualPrices = const {},
    Map<int, double> discounts = const {},
    double orderDiscount = 0,
  }) {
    final lines = <PosRecord>[];
    final taxes = <int, double>{};
    final discountBases = <int?, ({PosRecord? tax, double amount})>{};
    final discountProduct = data['order_discount_product'] as PosRecord?;
    var net = 0.0;
    void addLine(PosRecord line, PosRecord? tax, double extended) {
      final rate = number(tax?['amount']) / 100;
      final base = tax?['price_include'] == true
          ? extended / (1 + rate)
          : extended;
      final taxAmount = base * rate;
      net += roundTo(base, precision);
      if (tax != null) {
        final id = tax['id'] as int;
        final amount = data['global_tax'] == true
            ? taxAmount
            : roundTo(taxAmount, precision);
        taxes.update(id, (value) => value + amount, ifAbsent: () => amount);
      }
      lines.add({
        ...line,
        'price_subtotal': roundTo(base, precision),
        'price_subtotal_incl': roundTo(base + taxAmount, precision),
        'tax_ids': [
          [
            6,
            0,
            if (tax != null) [tax['id']] else <int>[],
          ],
        ],
      });
    }

    final entries = [
      for (final item in cart.entries)
        (
          id: item.key,
          quantity: item.value,
          manualPrice: manualPrices[item.key],
          discount: discounts[item.key] ?? 0.0,
        ),
      for (final item in quickItems)
        (
          id: item.productId,
          quantity: item.quantity,
          manualPrice: item.price,
          discount: item.discount,
        ),
    ];
    for (final entry in entries) {
      final product = products.where((p) => p['id'] == entry.id).firstOrNull;
      if (product == null || product['unsupported'] == true) {
        throw const FormatException(
          'Hay un producto que ya no está disponible en la caja.',
        );
      }
      final tax = product['tax'] as PosRecord?;
      final price =
          entry.manualPrice ?? unitPrice(product, entry.quantity, time);
      if (!price.isFinite || price < 0) {
        throw const FormatException(
          'El producto tiene un precio incompatible.',
        );
      }
      if (!validDiscount(entry.discount)) {
        throw const FormatException('El descuento debe estar entre 0 y 100%.');
      }
      final extended = price * entry.quantity * (1 - entry.discount / 100);
      if (orderDiscount > 0 &&
          entry.id != discountProduct?['id'] &&
          entry.id != data['tip_product']) {
        discountBases.update(
          tax?['id'] as int?,
          (value) => (tax: tax, amount: value.amount + extended),
          ifAbsent: () => (tax: tax, amount: extended),
        );
      }
      addLine(
        {
          'product_id': entry.id,
          'full_product_name': product['display_name'],
          'qty': entry.quantity,
          'price_unit': price,
          if (entry.manualPrice != null) 'price_type': 'manual',
          if (entry.discount > 0) 'discount': entry.discount,
        },
        tax,
        extended,
      );
    }
    if (!validDiscount(orderDiscount)) {
      throw const FormatException('El descuento debe estar entre 0 y 100%.');
    }
    if (orderDiscount > 0) {
      final product = discountProduct;
      if (product == null) {
        throw const FormatException(
          'El descuento global no está disponible en esta caja.',
        );
      }
      // POS groups global discount lines by the taxes of the eligible items.
      for (final entry in discountBases.values) {
        final price = -roundTo(entry.amount * orderDiscount / 100, precision);
        if (price == 0) continue;
        addLine(
          {
            'product_id': product['id'],
            'full_product_name': product['name'],
            'qty': 1,
            'price_unit': price,
            'extra_tax_data': {'discount_percentage': orderDiscount},
          },
          entry.tax,
          price,
        );
      }
    }
    final tax = taxes.values.fold(
      0.0,
      (total, value) => total + roundTo(value, precision),
    );
    return Quote(
      lines,
      roundTo(net, precision),
      roundTo(tax, precision),
      pricelistId: pricelistId,
    );
  }

  double scaleUnitPrice(PosRecord product, {double? manualPrice}) => roundTo(
    priceWithTax(product, manualPrice ?? number(product['lst_price'])),
    precision,
  );

  double priceWithTax(PosRecord product, double price) =>
      price * _taxFactor(product);

  double priceWithoutAddedTax(PosRecord product, double price) =>
      price / _taxFactor(product);

  double _taxFactor(PosRecord product) {
    final tax = product['tax'] as PosRecord?;
    return tax?['price_include'] == true ? 1 : 1 + number(tax?['amount']) / 100;
  }

  double payable(Quote quote, PosRecord method) {
    final rounding = data['rounding'] as PosRecord?;
    if (rounding == null ||
        (data['cash_only'] == true && method['type'] != 'cash')) {
      return quote.total;
    }
    return roundTo(
      quote.total,
      number(rounding['rounding']),
      rounding['rounding_method'] as String,
    );
  }
}

bool validDiscount(double value) =>
    value.isFinite && value >= 0 && value <= 100;

double? weightInSaleUnit(PosRecord product, int grams) {
  final unit = (product['uom_id'] as List?)?.last.toString().toLowerCase();
  return switch (unit) {
    'g' || 'gram' || 'grams' || 'gramo' || 'gramos' => grams.toDouble(),
    'kg' ||
    'kilogram' ||
    'kilograms' ||
    'kilogramo' ||
    'kilogramos' => grams / 1000,
    _ => null,
  };
}

double weightPriceStep(PosRecord product, int grams) {
  final rounding = number(product['uom_rounding']);
  return weightInSaleUnit(product, grams) ?? (rounding > 0 ? rounding : .001);
}

String localTicketCode(String utcDate, int register, Object sequence) {
  final timestamp = DateTime.parse('${utcDate}Z').toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return 'C$register-${timestamp.year}${two(timestamp.month)}${two(timestamp.day)}-'
      '${two(timestamp.hour)}${two(timestamp.minute)}${two(timestamp.second)}-$sequence';
}

class Quote {
  Quote(this.lines, this.net, this.tax, {this.pricelistId});
  final List<PosRecord> lines;
  final double net;
  final double tax;
  final int? pricelistId;
  double get total => net + tax;
}

class ActiveOrder {
  ActiveOrder(
    this.id, {
    Map<int, num>? items,
    List<QuickSaleLine>? quickItems,
    Map<int, PosRecord>? scannedProducts,
    Map<int, double>? manualPrices,
    Map<int, double>? discounts,
    Map<int, double>? minimumWeights,
    List<String>? lineOrder,
    this.lastScannedProductId,
    this.customerId,
    this.manualPricelistId,
    this.orderDiscount = 0,
  }) : items = items ?? {},
       quickItems = quickItems ?? [],
       scannedProducts = scannedProducts ?? {},
       manualPrices = manualPrices ?? {},
       discounts = discounts ?? {},
       minimumWeights = minimumWeights ?? {},
       lineOrder = lineOrder ?? [];

  final int id;
  final Map<int, num> items;
  final List<QuickSaleLine> quickItems;
  final Map<int, PosRecord> scannedProducts;
  final Map<int, double> manualPrices;
  final Map<int, double> discounts;
  final Map<int, double> minimumWeights;
  final List<String> lineOrder;
  int? lastScannedProductId;

  List<String> get orderedLineKeys {
    final available = {
      for (final id in items.keys) 'product:$id',
      for (var index = 0; index < quickItems.length; index++) 'quick:$index',
    };
    return {...lineOrder.where(available.contains), ...available}.toList();
  }

  List<({int productId, int? quickIndex})> get orderedLines => [
    for (final key in orderedLineKeys)
      if (key.startsWith('product:'))
        (productId: int.parse(key.substring(8)), quickIndex: null)
      else
        (
          productId: quickItems[int.parse(key.substring(6))].productId,
          quickIndex: int.parse(key.substring(6)),
        ),
  ];

  void captureLineOrder() {
    final keys = orderedLineKeys;
    lineOrder
      ..clear()
      ..addAll(keys);
  }

  void removedQuickLine(int index) {
    final keys = [
      for (final key in orderedLineKeys)
        if (key != 'quick:$index')
          if (key.startsWith('quick:') && int.parse(key.substring(6)) > index)
            'quick:${int.parse(key.substring(6)) - 1}'
          else
            key,
    ];
    lineOrder
      ..clear()
      ..addAll(keys);
  }

  int? manualPricelistId;
  double orderDiscount;
  bool get isEmpty => items.isEmpty && quickItems.isEmpty;
  int? customerId;

  factory ActiveOrder.fromJson(PosRecord data) => ActiveOrder(
    data['id'] as int,
    customerId: data['customer'] as int?,
    manualPricelistId: data['manual_pricelist'] as int?,
    orderDiscount: number(data['order_discount']),
    lineOrder: List<String>.from(data['line_order'] as List? ?? []),
    lastScannedProductId: data['last_scanned_product'] as int?,
    items: (data['items'] as Map<String, dynamic>).map(
      (key, value) => MapEntry(int.parse(key), value as num),
    ),
    quickItems: rows(
      data['quick_items'] ?? [],
    ).map(QuickSaleLine.fromJson).toList(),
    scannedProducts: {
      for (final product in rows(data['scanned_products'] ?? []))
        product['id'] as int: product,
    },
    manualPrices: (data['manual_prices'] as PosRecord? ?? {}).map(
      (key, value) => MapEntry(int.parse(key), number(value)),
    ),
    discounts: (data['discounts'] as PosRecord? ?? {}).map(
      (key, value) => MapEntry(int.parse(key), number(value)),
    ),
    minimumWeights: (data['minimum_weights'] as PosRecord? ?? {}).map(
      (key, value) => MapEntry(int.parse(key), number(value)),
    ),
  );

  PosRecord toJson() => {
    'id': id,
    'customer': customerId,
    if (manualPricelistId != null) 'manual_pricelist': manualPricelistId,
    if (orderDiscount > 0) 'order_discount': orderDiscount,
    'items': items.map((id, quantity) => MapEntry(id.toString(), quantity)),
    'quick_items': quickItems.map((item) => item.toJson()).toList(),
    'line_order': orderedLineKeys,
    if (lastScannedProductId != null)
      'last_scanned_product': lastScannedProductId,
    if (scannedProducts.isNotEmpty)
      'scanned_products': scannedProducts.values.toList(),
    if (manualPrices.isNotEmpty)
      'manual_prices': manualPrices.map((id, price) => MapEntry('$id', price)),
    if (discounts.isNotEmpty)
      'discounts': discounts.map((id, discount) => MapEntry('$id', discount)),
    if (minimumWeights.isNotEmpty)
      'minimum_weights': minimumWeights.map(
        (id, weight) => MapEntry('$id', weight),
      ),
  };
}

class QuickSaleLine {
  const QuickSaleLine(
    this.productId,
    this.price,
    this.quantity, {
    this.discount = 0,
  });

  final int productId;
  final double price;
  final int quantity;
  final double discount;

  factory QuickSaleLine.fromJson(PosRecord data) => QuickSaleLine(
    data['product'] as int,
    number(data['price']),
    data['qty'] as int,
    discount: number(data['discount']),
  );

  PosRecord toJson() => {
    'product': productId,
    'price': price,
    'qty': quantity,
    if (discount > 0) 'discount': discount,
  };
}

double weightForPrice(double price, double unitPrice, double increment) {
  if (!price.isFinite || !unitPrice.isFinite || price <= 0 || unitPrice <= 0) {
    throw const FormatException('Ingresa un precio mayor que cero.');
  }
  final weight = roundQuantity(price / unitPrice, increment);
  return weight < increment ? increment : weight;
}

typedef PaymentPart = ({PosRecord method, double amount});

class PaymentSummary {
  PaymentSummary(Catalog catalog, Quote quote, List<PaymentPart> payments) {
    if (payments.any((p) => !p.amount.isFinite || p.amount < 0)) {
      throw const FormatException('Revisa los importes de los pagos.');
    }
    final nonCash = payments
        .where((p) => p.method['type'] != 'cash')
        .fold(0.0, (sum, p) => sum + p.amount);
    cash = payments
        .where((p) => p.method['type'] == 'cash')
        .fold(0.0, (sum, p) => sum + p.amount);
    received = roundTo(nonCash + cash, catalog.precision);
    final rounding = catalog.data['rounding'] as PosRecord?;
    due = quote.total;
    if (rounding != null) {
      final onlyCash = catalog.data['cash_only'] == true;
      if (!onlyCash || payments.any((p) => p.method['type'] == 'cash')) {
        final residual = onlyCash ? quote.total - nonCash : quote.total;
        due =
            (onlyCash ? nonCash : 0) +
            roundTo(
              residual,
              number(rounding['rounding']),
              rounding['rounding_method'] as String,
            );
      }
    }
    due = roundTo(due, catalog.precision);
    adjustment = roundTo(due - quote.total, catalog.precision);
    remaining = roundTo(due > received ? due - received : 0, catalog.precision);
    change = roundTo(received > due ? received - due : 0, catalog.precision);
    final methods = payments.map((p) => p.method['id']).toSet();
    valid =
        payments.isNotEmpty &&
        methods.length == payments.length &&
        payments.where((p) => p.method['type'] == 'cash').length <= 1 &&
        payments.every(
          (p) => p.amount > 0 || (due == 0 && payments.length == 1),
        ) &&
        nonCash <=
            (catalog.data['cash_only'] == true ? quote.total : due) +
                catalog.precision / 2 &&
        change <= cash + catalog.precision / 2 &&
        remaining == 0;
  }

  late final double cash;
  late final double received;
  late double due;
  late final double adjustment;
  late final double remaining;
  late final double change;
  late final bool valid;
}

PosRecord paidOrder({
  required Catalog catalog,
  required Quote quote,
  required PosRecord method,
  required DateTime time,
  required String Function() uuid,
  int? customer,
  double? tendered,
  List<PaymentPart>? payments,
}) {
  final parts =
      payments ??
      [
        (
          method: method,
          amount: method['type'] == 'cash'
              ? roundTo(
                  tendered ?? catalog.payable(quote, method),
                  catalog.precision,
                )
              : catalog.payable(quote, method),
        ),
      ];
  if (parts.any((part) => !part.amount.isFinite || part.amount < 0)) {
    throw const FormatException('Revisa los importes de los pagos.');
  }
  final normalized = [
    for (final part in parts)
      (method: part.method, amount: roundTo(part.amount, catalog.precision)),
  ];
  if (normalized.any(
    (part) => !catalog.methods.any(
      (m) => m['id'] == part.method['id'] && m['type'] == part.method['type'],
    ),
  )) {
    throw const FormatException(
      'El método de pago no está disponible en esta caja.',
    );
  }
  final summary = PaymentSummary(catalog, quote, normalized);
  if (!summary.valid) {
    throw const FormatException(
      'Los pagos deben cubrir el total y el cambio debe corresponder al efectivo.',
    );
  }
  final date = odooDate(time);
  return {
    'uuid': uuid(),
    'session_id': catalog.session,
    'company_id': catalog.company,
    'pricelist_id': catalog.data['pricelist'] ?? false,
    'partner_id': customer ?? false,
    'date_order': date,
    'state': 'paid',
    'amount_tax': quote.tax,
    'amount_total': catalog.data['cash_only'] == true
        ? quote.total
        : summary.due,
    'amount_paid': summary.due,
    'amount_return': summary.change,
    'receipt_before_rounding': roundTo(quote.total, catalog.precision),
    'receipt_rounding': summary.adjustment,
    'receipt_payments': [
      for (final part in normalized)
        {
          'payment_method_id': [part.method['id'], part.method['name']],
          'amount': part.amount,
        },
    ],
    'lines': [
      for (final line in quote.lines)
        [
          0,
          0,
          {...line, 'uuid': uuid()},
        ],
    ],
    'payment_ids': [
      for (final part in normalized)
        [
          0,
          0,
          {
            'uuid': uuid(),
            'amount': part.amount,
            'payment_date': date,
            'payment_method_id': part.method['id'],
          },
        ],
    ],
  };
}

double refundableQuantity(PosRecord line) {
  final remaining = number(line['qty']) - number(line['refunded_qty']);
  return remaining > 0 ? double.parse(remaining.toStringAsFixed(6)) : 0;
}

bool validRefundQuantities(PosRecord original, Map<int, double> quantities) {
  final available = {
    for (final line in rows(original['refund_lines']))
      line['id'] as int: refundableQuantity(line),
  };
  return quantities.isNotEmpty &&
      quantities.entries.every(
        (entry) =>
            entry.value.isFinite &&
            entry.value > 0 &&
            entry.value <= (available[entry.key] ?? 0),
      );
}

Quote cashRefundQuote(
  Catalog current,
  PosRecord original,
  Map<int, double> quantities,
) {
  if (!validRefundQuantities(original, quantities)) {
    throw const FormatException(
      'Las cantidades disponibles para devolver cambiaron. Revisa el pedido.',
    );
  }
  final lines = <PosRecord>[];
  var net = 0.0;
  var tax = 0.0;
  for (final line in rows(original['refund_lines'])) {
    final quantity = quantities[line['id']];
    if (quantity == null) continue;
    final sold = number(line['qty']);
    final returned = number(line['refunded_qty']);
    double refundAmount(String field) {
      final originalAmount = number(line[field]);
      return roundTo(originalAmount * returned / sold, current.precision) -
          roundTo(
            originalAmount * (returned + quantity) / sold,
            current.precision,
          );
    }

    final subtotal = refundAmount('price_subtotal');
    final gross = refundAmount('price_subtotal_incl');
    net += subtotal;
    tax += gross - subtotal;
    lines.add({
      'refunded_orderline_id': line['id'],
      'product_id': relation(line['product_id']),
      'product_uom_id': line['product_uom_id'],
      'full_product_name': line['full_product_name'],
      'qty': -quantity,
      'price_unit': line['price_unit'],
      'price_type': 'automatic',
      'discount': line['discount'],
      'tax_ids': [
        [6, 0, line['tax_ids']],
      ],
      'price_subtotal': subtotal,
      'price_subtotal_incl': gross,
    });
  }
  return Quote(
    lines,
    roundTo(net, current.precision),
    roundTo(tax, current.precision),
  );
}

PosRecord cashRefundOrder(
  Catalog current,
  PosRecord original,
  int id,
  String date,
  String Function() uuid,
  Map<int, double> quantities,
) {
  final quote = cashRefundQuote(current, original, quantities);
  final amount = current.payable(quote, const {'type': 'cash'});
  return <String, dynamic>{
    'uuid': uuid(),
    'flu_refund_of': id,
    'session_id': current.session,
    'company_id': current.company,
    'partner_id': relation(original['partner_id']) ?? false,
    'pricelist_id': relation(original['pricelist_id']) ?? false,
    'date_order': date,
    'state': 'paid',
    'is_refund': true,
    'amount_total': current.data['cash_only'] == true ? quote.total : amount,
    'amount_paid': amount,
    'amount_tax': quote.tax,
    'amount_return': 0,
    'receipt_before_rounding': roundTo(quote.total, current.precision),
    'receipt_rounding': roundTo(amount - quote.total, current.precision),
    'lines': [
      for (final line in quote.lines)
        [
          0,
          0,
          {...line, 'uuid': uuid()}..remove('product_uom_id'),
        ],
    ],
    'payment_ids': [
      [
        0,
        0,
        {
          'uuid': uuid(),
          'payment_date': date,
          'amount': amount,
          'payment_method_id': original['refund_method'],
        },
      ],
    ],
  };
}
