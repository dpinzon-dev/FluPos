import 'package:flu_pos/presentation/settings/register_check_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'cambia la hora programada y la lee de nuevo al abrir el ajuste',
    (tester) async {
      const channel = MethodChannel('flupos/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var minutes = 8 * 60;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'registerCheckTime') return minutes;
        expect(call.method, 'setRegisterCheckTime');
        minutes = (call.arguments as Map)['minutes'] as int;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const settings = MaterialApp(
        home: Scaffold(body: RegisterCheckSetting()),
      );
      await tester.pumpWidget(settings);
      await tester.pumpAndSettle();
      expect(find.text('8:00 AM'), findsOneWidget);

      await tester.tap(find.byType(ListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), '7');
      await tester.enterText(find.byType(TextField).at(1), '45');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(minutes, 7 * 60 + 45);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(settings);
      await tester.pumpAndSettle();
      expect(find.text('7:45 AM'), findsOneWidget);
    },
  );
}
