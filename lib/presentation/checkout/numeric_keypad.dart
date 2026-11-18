import 'package:flutter/material.dart';
import 'package:flu_pos/presentation/app_language.dart';

String editNumber(String current, String key, int decimals) {
  if (key == 'C') return '';
  if (key == '⌫') {
    return current.isEmpty ? '' : current.substring(0, current.length - 1);
  }
  if (key == ',') {
    if (decimals == 0 || current.contains('.')) return current;
    return current.isEmpty ? '0.' : '$current.';
  }
  if (current.length + key.length > 14 ||
      (current.contains('.') &&
          current.split('.').last.length + key.length > decimals)) {
    return current;
  }
  return '$current$key';
}

class NumericKeypad extends StatelessWidget {
  const NumericKeypad({
    super.key,
    required this.bottomKeys,
    required this.onKey,
  });

  static const keyHeight = 64.0;
  static final keyShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );

  final List<String> bottomKeys;
  final ValueChanged<String> onKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final keyStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, keyHeight),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      visualDensity: VisualDensity.standard,
      backgroundColor: colors.surfaceContainerHighest,
      foregroundColor: colors.onSurface,
      side: BorderSide.none,
      shape: keyShape,
      textStyle: theme.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return Column(
      children: [
        for (final row in [
          const ['7', '8', '9'],
          const ['4', '5', '6'],
          const ['1', '2', '3'],
          bottomKeys,
        ])
          Row(
            children: [
              for (final key in row)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: key.isEmpty
                        ? const SizedBox()
                        : OutlinedButton(
                            style: keyStyle,
                            onPressed: () => onKey(key),
                            child: Text(key),
                          ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class NumericEntrySheet extends StatefulWidget {
  const NumericEntrySheet({
    super.key,
    required this.title,
    required this.productName,
    required this.unit,
    required this.decimals,
    required this.bottomKeys,
    required this.format,
    required this.preview,
    this.initial = '',
    this.decimalKey = ',',
    this.allowZero = false,
    this.emptyAsZero = false,
  });
  final String title;
  final String productName;
  final String unit;
  final int decimals;
  final List<String> bottomKeys;
  final String Function(String) format;
  final String Function(double) preview;
  final String initial;
  final String decimalKey;
  final bool allowZero;
  final bool emptyAsZero;

  @override
  State<NumericEntrySheet> createState() => _NumericEntrySheetState();
}

class _NumericEntrySheetState extends State<NumericEntrySheet> {
  String? digits;
  @override
  Widget build(BuildContext context) {
    final current = digits ?? widget.initial;
    final value = current.isEmpty && widget.emptyAsZero
        ? 0.0
        : double.tryParse(current);
    String? result;
    String? error;
    if (value != null && (value > 0 || (widget.allowZero && value == 0))) {
      try {
        result = widget.preview(value);
      } on FormatException catch (e) {
        error = e.message;
      }
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.productName,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(widget.title, style: Theme.of(context).textTheme.bodyLarge),
            ListTile(
              titleTextStyle: Theme.of(context).textTheme.headlineSmall,
              title: Text(
                '${widget.format(current.isEmpty ? '0' : current)} ${widget.unit}',
              ),
              trailing: OutlinedButton(
                onPressed: () => setState(() => digits = ''),
                child: const Text('C'),
              ),
            ),
            if (result != null) Text(result),
            if (error != null) Text(context.tr(error)),
            NumericKeypad(
              bottomKeys: widget.bottomKeys,
              onKey: (key) => setState(
                () => digits = editNumber(
                  digits ?? '',
                  key == widget.decimalKey ? ',' : key,
                  widget.decimals,
                ),
              ),
            ),
            FilledButton(
              onPressed: result == null
                  ? null
                  : () => Navigator.pop(context, value),
              child: Text(context.tr('Aceptar')),
            ),
          ],
        ),
      ),
    );
  }
}
