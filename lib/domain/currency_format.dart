/// Cashier display and input conventions. Odoo supplies the currency,
/// accounting precision and rounding. Add overrides here by ISO code.
class CurrencyFormat {
  const CurrencyFormat({
    this.groupSeparator = '.',
    this.decimalSeparator = ',',
    this.wholeAmountKeys = const ['0', '', ''],
  });

  final String groupSeparator;
  final String decimalSeparator;
  final List<String> wholeAmountKeys;

  static const overrides = {
    'COP': CurrencyFormat(wholeAmountKeys: ['0', '00', '000']),
  };

  static CurrencyFormat forCode(String code) =>
      overrides[code] ?? const CurrencyFormat();

  List<String> keypad(int decimals) =>
      decimals == 0 ? wholeAmountKeys : ['0', decimalSeparator, ''];

  String format(String input) {
    final parts = input.split('.');
    final integer = parts.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final grouped = integer.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => groupSeparator,
    );
    return parts.length == 1
        ? grouped
        : '$grouped$decimalSeparator${parts.last}';
  }
}
