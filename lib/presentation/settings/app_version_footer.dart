import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/presentation/app_language.dart';

class AppVersionFooter extends StatefulWidget {
  const AppVersionFooter({super.key});

  @override
  State<AppVersionFooter> createState() => _AppVersionFooterState();
}

class _AppVersionFooterState extends State<AppVersionFooter> {
  late final info = readInfo();

  Future<Map<String, Object?>?> readInfo() async {
    try {
      return await const MethodChannel(
        'flupos/device',
      ).invokeMapMethod<String, Object?>('appInfo');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: info,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final text = data == null
          ? snapshot.connectionState == ConnectionState.done
                ? context.tr('Versión no disponible')
                : '${context.tr('Versión')}…'
          : '${data['name']}\n${context.tr('Versión')} ${data['version']} (${data['buildNumber']})';
      return Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    },
  );
}
