import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/application/background_register.dart';
import 'package:flu_pos/presentation/connection/connection_page.dart';
import 'package:flu_pos/presentation/sale_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FluPos());
}

@pragma('vm:entry-point')
Future<void> checkRegisterInBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await refreshBackgroundRegister();
  } on Exception {
    // The next scheduled run or foreground sync will check again.
  } finally {
    await backgroundRegisterChannel.invokeMethod<void>('finished');
  }
}

class FluPos extends StatefulWidget {
  const FluPos({super.key});
  @override
  State<FluPos> createState() => _FluPosState();
}

class _FluPosState extends State<FluPos> with WidgetsBindingObserver {
  static const wine = Color(0xFF682F4D);

  final register = Register();
  late final Future<void> ready = register.open();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        ready.then<void>((_) async {
          if (mounted) await register.sync();
        }, onError: (Object _) {}),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    register.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: register,
    builder: (context, _) => MaterialApp(
      locale: Locale(register.language),
      supportedLocales: appLanguages.keys.map(Locale.new),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: register.themeMode,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: wine,
          brightness: Brightness.dark,
        ),
      ),
      title: 'FluPos',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: wine,
          primary: wine,
          onPrimary: Colors.white,
        ),
        cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: FutureBuilder<void>(
        future: ready,
        builder: (context, state) {
          if (state.hasError) {
            return Scaffold(
              body: Center(
                child: Text('Error de almacenamiento: ${state.error}'),
              ),
            );
          }
          if (state.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return ListenableBuilder(
            listenable: register,
            builder: (context, _) => register.catalog == null
                ? ConnectionPage(register: register)
                : SalePage(register: register),
          );
        },
      ),
    ),
  );
}
