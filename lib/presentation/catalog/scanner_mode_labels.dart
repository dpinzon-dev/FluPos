import 'package:flu_pos/domain/scanner_mode.dart';

extension ScannerModeLabels on ScannerMode {
  String get label => switch (this) {
    ScannerMode.tap => 'Por toque',
    ScannerMode.hold => 'Mantener pulsado',
    ScannerMode.automatic => 'Automático',
  };

  String get description => switch (this) {
    ScannerMode.tap => 'Pulsa Escanear para leer un solo código.',
    ScannerMode.hold =>
      'Mantén pulsado el botón para leer. Suelta para pausar.',
    ScannerMode.automatic =>
      'Lee códigos continuamente. Puedes pausar con el botón.',
  };
}
