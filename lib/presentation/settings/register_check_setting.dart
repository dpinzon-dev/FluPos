import 'package:flu_pos/presentation/app_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class RegisterCheckSetting extends StatefulWidget {
  const RegisterCheckSetting({super.key});

  @override
  State<RegisterCheckSetting> createState() => _RegisterCheckSettingState();
}

class _RegisterCheckSettingState extends State<RegisterCheckSetting> {
  static const _channel = MethodChannel('flupos/device');
  late Future<TimeOfDay> _time = _readTime();
  bool _editing = false;

  Future<TimeOfDay> _readTime() async {
    final minutes = await _channel.invokeMethod<int>('registerCheckTime');
    if (minutes == null || minutes < 0 || minutes >= 24 * 60) {
      throw const FormatException();
    }
    return TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  }

  Future<void> _editTime(TimeOfDay time) async {
    setState(() => _editing = true);
    try {
      final chosen = await showTimePicker(
        context: context,
        initialTime: time,
        helpText: context.tr('Hora de consulta de caja'),
      );
      if (!mounted || chosen == null || chosen == time) return;
      await _channel.invokeMethod<void>('setRegisterCheckTime', {
        'minutes': chosen.hour * 60 + chosen.minute,
      });
      if (mounted) {
        setState(() {
          _time = Future.value(chosen);
        });
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr('No se pudo guardar la hora de consulta.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<TimeOfDay>(
    future: _time,
    builder: (context, snapshot) {
      final time = snapshot.data;
      return ListTile(
        leading: const Icon(Icons.schedule),
        title: Text(context.tr('Hora de consulta de caja')),
        subtitle: Text(
          snapshot.hasError
              ? context.tr(
                  'No se pudo leer la hora de consulta. Toca para reintentar.',
                )
              : context.tr('Hora de Colombia'),
        ),
        trailing: time == null ? null : Text(time.format(context)),
        onTap: snapshot.hasError
            ? () => setState(() {
                _time = _readTime();
              })
            : time == null || _editing
            ? null
            : () => _editTime(time),
      );
    },
  );
}
