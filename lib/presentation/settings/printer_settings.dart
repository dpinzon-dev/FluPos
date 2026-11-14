import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/app_language.dart';

const printerWidths = {58: 384, 80: 576, 76: 512, 57: 384, 112: 832};

bool printsBluetoothLogo(Map<String, dynamic> settings) =>
    settings['print_logo'] != false;

const printerComponentUnavailable =
    'La impresión requiere el APK actualizado de FluPos para Android. Si estás depurando, detén la app y vuelve a ejecutarla.';

String printerError(BuildContext context, PlatformException error) =>
    context.tr(switch (error.code) {
      'bluetooth_off' => 'Activa Bluetooth en Android.',
      'bluetooth_permission' => 'Permite el acceso a dispositivos cercanos.',
      _ => 'No se pudo enviar el recibo a la impresora Bluetooth.',
    });

class PrinterSettings extends StatelessWidget {
  const PrinterSettings({super.key, required this.register});
  final Register register;

  Future<void> select(BuildContext context) async {
    try {
      final paired =
          await const MethodChannel(
            'flupos/device',
          ).invokeListMethod<Map>('pairedPrinters') ??
          [];
      if (!context.mounted) return;
      final chosen = await showDialog<Map>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(context.tr('Impresoras vinculadas')),
          children: [
            if (paired.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.tr(
                    'Vincula la impresora en los ajustes Bluetooth de Android.',
                  ),
                ),
              ),
            for (final device in paired)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, device),
                child: ListTile(
                  title: Text(device['name'] as String),
                  subtitle: Text(device['address'] as String),
                ),
              ),
          ],
        ),
      );
      if (chosen != null) {
        await register.saveSettings(
          printSettings: {
            ...register.printer,
            ...Map<String, dynamic>.from(chosen),
            'direct': true,
          },
        );
      }
    } on PlatformException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(printerError(context, error))));
      }
    } on MissingPluginException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr(printerComponentUnavailable))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = register.printer;
    final direct = settings['direct'] == true;
    return Column(
      children: [
        SwitchListTile(
          title: Text(context.tr('Impresión directa')),
          subtitle: Text(context.tr('Impresora térmica Bluetooth ESC/POS')),
          value: direct,
          onChanged: (value) async {
            if (value && settings['address'] == null) {
              await select(context);
            } else {
              await register.saveSettings(
                printSettings: {...settings, 'direct': value},
              );
            }
          },
        ),
        if (direct) ...[
          SwitchListTile(
            title: Text(context.tr('Imprimir logo en Bluetooth')),
            value: printsBluetoothLogo(settings),
            onChanged: (value) => register.saveSettings(
              printSettings: {...settings, 'print_logo': value},
            ),
          ),
          ListTile(
            title: Text(context.tr('Impresora Bluetooth')),
            subtitle: Text(settings['name'] as String),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => select(context),
          ),
          ListTile(
            title: Text(context.tr('Ancho del papel')),
            trailing: DropdownButton<int>(
              value: settings['paper'] as int? ?? 58,
              items: [
                for (final width in printerWidths.keys)
                  DropdownMenuItem(value: width, child: Text('$width mm')),
              ],
              onChanged: (value) => register.saveSettings(
                printSettings: {...settings, 'paper': value, 'dots': null},
              ),
            ),
          ),
          ListTile(
            title: Text(context.tr('Ancho imprimible')),
            subtitle: Text(context.tr('Ajusta los puntos según tu impresora')),
            trailing: DropdownButton<int>(
              value:
                  settings['dots'] as int? ??
                  printerWidths[settings['paper'] as int? ?? 58],
              items: [
                for (final dots in [
                  256,
                  320,
                  384,
                  416,
                  432,
                  448,
                  512,
                  576,
                  640,
                  832,
                ])
                  DropdownMenuItem(value: dots, child: Text('$dots')),
              ],
              onChanged: (value) => register.saveSettings(
                printSettings: {...settings, 'dots': value},
              ),
            ),
          ),
        ],
      ],
    );
  }
}
