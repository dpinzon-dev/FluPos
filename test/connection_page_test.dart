import 'dart:convert';

import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/main.dart';
import 'package:flu_pos/presentation/connection/connection_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  testWidgets(
    'un registro sin clave abre inicio de sesión y conserva el carrito',
    (tester) async {
      databaseFactory = databaseFactorySqflitePlugin;
      addTearDown(() => databaseFactory = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const db = MethodChannel('com.tekartik.sqflite');
      const storage = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      messenger.setMockMethodCallHandler(db, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return 'D:/flupos-auth-test';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final statement = call.arguments['sql'] as String;
            if (statement == 'PRAGMA user_version') {
              return [
                  {'user_version': 14},
              ];
            }
            if (statement.contains('FROM register')) {
              return [
                {
                  'profile': jsonEncode({
                    'url': 'https://odoo.test',
                    'db': 'caja',
                    'uid': 17,
                  }),
                  'catalog': jsonEncode({'config': 7}),
                },
              ];
            }
            if (statement.contains('FROM active_orders')) {
              return [
                {
                  'payload': jsonEncode({
                    'active': 1,
                    'orders': [
                      {
                        'id': 1,
                        'items': {'10': 2},
                      },
                    ],
                  }),
                },
              ];
            }
            return <Map<String, Object?>>[];
          case 'execute':
            return call.arguments['inTransaction'] == true
                ? {'transactionId': 1}
                : null;
          default:
            throw StateError('Unexpected database call: ${call.method}');
        }
      });
      messenger.setMockMethodCallHandler(storage, (call) async {
        expect(call.method, 'read');
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(db, null);
        messenger.setMockMethodCallHandler(storage, null);
      });
      await tester.pumpWidget(const FluPos());
      await tester.pumpAndSettle();
      expect(
        find.text('Vuelve a iniciar sesión en Odoo para continuar.'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(' | '),
      );
      expect(find.text('Iniciar sesión'), findsOneWidget);
      expect(find.text('https://odoo.test'), findsOneWidget);
      expect(find.text('caja'), findsOneWidget);
      final register = tester
          .widget<ConnectionPage>(find.byType(ConnectionPage))
          .register;
      expect(register.canSell, isFalse);
      expect(register.cart, {10: 2});
      register.quantity(10, 1);
      expect(register.cart, {10: 2});
      await tester.pumpWidget(const SizedBox());
    },
  );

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
