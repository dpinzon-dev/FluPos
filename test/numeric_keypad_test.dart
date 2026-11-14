import 'package:flu_pos/presentation/checkout/numeric_keypad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ordena las filas como una calculadora y conserva las teclas inferiores',
    (tester) async {
      for (final bottomKeys in [
        const ['0', '00', '000'],
        const [',', '0', '00'],
      ]) {
        final pressed = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NumericKeypad(bottomKeys: bottomKeys, onKey: pressed.add),
            ),
          ),
        );

        final top = tester.getCenter(find.text('7'));
        final middle = tester.getCenter(find.text('4'));
        final lower = tester.getCenter(find.text('1'));
        final bottom = tester.getCenter(find.text(bottomKeys.first));
        expect(top.dy, lessThan(middle.dy));
        expect(middle.dy, lessThan(lower.dy));
        expect(lower.dy, lessThan(bottom.dy));

        for (final keys in [
          const ['7', '8', '9'],
          const ['4', '5', '6'],
          const ['1', '2', '3'],
          bottomKeys,
        ]) {
          final positions = keys.map((key) => tester.getCenter(find.text(key)));
          expect(
            positions.map((position) => position.dy).toSet(),
            hasLength(1),
          );
          expect(
            positions.map((position) => position.dx),
            orderedEquals([
              top.dx,
              tester.getCenter(find.text('8')).dx,
              tester.getCenter(find.text('9')).dx,
            ]),
          );
        }

        await tester.tap(find.text(bottomKeys.last));
        expect(pressed, [bottomKeys.last]);
      }
    },
  );
}
