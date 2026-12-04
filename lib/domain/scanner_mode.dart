enum ScannerMode { tap, hold, automatic }

const defaultScannerSeconds = 8;
const minScannerSeconds = 3;
const maxScannerSeconds = 30;

int parseScannerSeconds(Object? value) =>
    value is int && value >= minScannerSeconds && value <= maxScannerSeconds
    ? value
    : defaultScannerSeconds;

ScannerMode parseScannerMode(Object? value) =>
    ScannerMode.values.where((mode) => mode.name == value).firstOrNull ??
    ScannerMode.tap;
