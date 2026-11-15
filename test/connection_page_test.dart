import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/connection/connection_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('el ojo muestra y oculta la contraseña sin borrar el texto', (
    tester,
  ) async {
    final register = Register();
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(home: ConnectionPage(register: register)),
    );

    final field = find.widgetWithText(TextFormField, 'Password');
    final password = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    final show = find.byTooltip('Show password');
    final hide = find.byTooltip('Hide password');

    expect(tester.widget<EditableText>(password).obscureText, isTrue);
    await tester.enterText(field, 'contraseña-de-prueba');
    await tester.tap(show);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(password).obscureText, isFalse);
    expect(
      tester.widget<EditableText>(password).controller.text,
      'contraseña-de-prueba',
    );

    await tester.tap(hide);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(password).obscureText, isTrue);
    expect(
      tester.widget<EditableText>(password).controller.text,
      'contraseña-de-prueba',
    );
  });
}
