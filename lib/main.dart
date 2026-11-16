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
  Timer? _authTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startAuthTimer();
  }

  void _startAuthTimer() {
    _authTimer?.cancel();
    _authTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(_checkAuthentication());
    });
  }

  Future<void> _checkAuthentication({bool syncOnResume = false}) async {
    try {
      await ready;
    } catch (_) {
      return;
    }
    if (!mounted) return;
    await register.checkAuthentication();
    if (mounted && syncOnResume) await register.sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startAuthTimer();
      unawaited(_checkAuthentication(syncOnResume: true));
    } else {
      _authTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _authTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    register.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: register,
    builder: (context, _) => MaterialApp(
      key: ValueKey(register.requiresSignIn),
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
            builder: (context, _) =>
                register.catalog == null || register.requiresSignIn
                ? ConnectionPage(register: register)
                : SalePage(register: register),
          );
        },
      ),
    ),
  );
}
