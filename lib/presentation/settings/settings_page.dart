import 'package:flutter/material.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/settings/register_check_setting.dart';
import 'package:flu_pos/presentation/settings/printer_settings.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.register});
  final Register register;

  Future<void> editPrecision(BuildContext context) async {
    var grams = register.weightGrams;
    final value = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(context.tr('Aproximar peso cada')),
          content: TextFormField(
            initialValue: '$grams',
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(suffixText: 'g'),
            onChanged: (value) =>
                update(() => grams = int.tryParse(value.trim()) ?? 0),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('Cancelar')),
            ),
            FilledButton(
              onPressed: grams > 0 && grams <= 1000
                  ? () => Navigator.pop(context, grams)
                  : null,
              child: Text(context.tr('Aceptar')),
            ),
          ],
        ),
      ),
    );
    if (value != null) await register.saveSettings(weightPrecision: value);
  }

  Future<void> pickProduct(BuildContext context) async {
    var query = '';
    final chosen = await showDialog<PosRecord>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final matches = register.quickProducts
              .where(
                (product) => (product['display_name'] as String)
                    .toLowerCase()
                    .contains(query),
              )
              .toList();
          return AlertDialog(
            title: Text(context.tr('Seleccionar producto de Odoo')),
            content: SizedBox(
              width: 420,
              height: 320,
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      labelText: context.tr('Buscar producto'),
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (value) =>
                        update(() => query = value.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: matches.isEmpty
                        ? Center(
                            child: Text(
                              context.tr('No hay productos disponibles.'),
                            ),
                          )
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (context, index) => ListTile(
                              title: Text(
                                matches[index]['display_name'] as String,
                              ),
                              onTap: () =>
                                  Navigator.pop(context, matches[index]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              if (register.quickProduct != null)
                TextButton(
                  onPressed: () => Navigator.pop(context, <String, dynamic>{}),
                  child: Text(context.tr('Desactivar')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.tr('Cancelar')),
              ),
            ],
          );
        },
      ),
    );
    if (chosen != null) await register.saveSettings(quickProduct: chosen);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Configuración'))),
    body: ListenableBuilder(
      listenable: register,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(context.tr('Borrar un dígito al cobrar')),
            subtitle: Text(context.tr('Desactivado: C borra todo el importe')),
            value: register.backspace,
            onChanged: (value) => register.saveSettings(eraseDigit: value),
          ),
          SwitchListTile(
            title: Text(context.tr('Priorizar mano izquierda')),
            subtitle: Text(
              context.tr(
                register.leftHanded
                    ? 'Carrito · Productos · Pedidos'
                    : 'Pedidos · Productos · Carrito',
              ),
            ),
            value: register.leftHanded,
            onChanged: (value) => register.saveSettings(left: value),
          ),
          ListTile(
            title: Text(context.tr('Moneda de la caja')),
            subtitle: Text(register.catalog!.currency),
          ),
          const RegisterCheckSetting(),
          SwitchListTile(
            title: Text(context.tr('Mostrar símbolo de moneda')),
            subtitle: Text(register.money(1000)),
            value: register.showCurrencySymbol,
            onChanged: (value) => register.saveSettings(symbol: value),
          ),
          ListTile(
            title: Text(context.tr('Tema')),
            trailing: DropdownButton<ThemeMode>(
              value: register.themeMode,
              items: [
                DropdownMenuItem(
                  value: ThemeMode.system,
                  child: Text(context.tr('Sistema')),
                ),
                DropdownMenuItem(
                  value: ThemeMode.light,
                  child: Text(context.tr('Claro')),
                ),
                DropdownMenuItem(
                  value: ThemeMode.dark,
                  child: Text(context.tr('Oscuro')),
                ),
              ],
              onChanged: (mode) => register.saveSettings(theme: mode),
            ),
          ),
          ListTile(
            title: Text(context.tr('Idioma')),
            trailing: DropdownButton<String>(
              value: register.language,
              items: [
                for (final language in appLanguages.entries)
                  DropdownMenuItem(
                    value: language.key,
                    child: Text(language.value),
                  ),
              ],
              onChanged: (language) => register.saveSettings(locale: language),
            ),
          ),
          PrinterSettings(register: register),
          const Divider(),
          const ListTile(title: Text('Pos Cashier Tools')),
          SwitchListTile(
            title: Text(context.tr('Calcular peso por precio')),
            subtitle: Text(
              context.tr('Ingresa el importe total de un producto pesable'),
            ),
            value: register.weightByPrice,
            onChanged: (value) => register.saveSettings(weightPrice: value),
          ),
          ListTile(
            title: Text(context.tr('Aproximar peso cada')),
            subtitle: Text('${register.weightGrams} g'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => editPrecision(context),
          ),
          ListTile(
            title: Text(context.tr('Agregado rápido')),
            subtitle: Text(
              register.quickProduct?['display_name'] as String? ??
                  context.tr('Seleccionar producto de Odoo'),
            ),
            onTap: () => pickProduct(context),
            trailing: IconButton(
              tooltip: context.tr('Agregado rápido'),
              icon: const Icon(Icons.error_outline),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(context.tr('Agregado rápido')),
                  content: Text(
                    context.tr(
                      'Elige un producto existente en el catálogo de Odoo, por ejemplo «Sin registro». El botón + del carrito permite venderlo con un precio unitario y una cantidad elegidos en cada venta.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.tr('Cerrar')),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!register.canSetPrice)
            ListTile(
              title: Text(
                context.tr(
                  'Tu usuario de Odoo no tiene permiso para cambiar precios.',
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
