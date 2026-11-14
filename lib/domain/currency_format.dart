/// Cashier display and input conventions. Odoo supplies the currency,
/// accounting precision and rounding. Add overrides here by ISO code.
class CurrencyFormat {
  const CurrencyFormat({
    this.groupSeparator = '.',
    this.decimalSeparator = ',',
    this.wholeAmountKeys = const ['0', '', ''],
    this.wholeAmountInput = false,
  });

  final String groupSeparator;
  final String decimalSeparator;
  final List<String> wholeAmountKeys;
  final bool wholeAmountInput;

  static const overrides = {
    'COP': CurrencyFormat(
      wholeAmountKeys: ['0', '00', '000'],
      wholeAmountInput: true,
    ),
  };

  static CurrencyFormat forCode(String code) =>
      overrides[code.trim().toUpperCase()] ?? const CurrencyFormat();

  int inputDecimals(int decimals) => wholeAmountInput ? 0 : decimals;

  List<String> keypad(int decimals) => inputDecimals(decimals) == 0
      ? wholeAmountKeys
      : ['0', decimalSeparator, ''];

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
