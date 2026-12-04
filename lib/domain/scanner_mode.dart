enum ScannerMode { tap, hold, automatic }

ScannerMode parseScannerMode(Object? value) =>
    ScannerMode.values.where((mode) => mode.name == value).firstOrNull ??
    ScannerMode.tap;
