import 'package:flutter/material.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/app_language.dart';

class CustomerPicker extends StatefulWidget {
  const CustomerPicker({super.key, required this.register});
  final Register register;

  @override
  State<CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<CustomerPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final customers = widget.register.catalog!.customers
        .where((r) => (r['name'] as String).toLowerCase().contains(query))
        .toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.45,
          child: Column(
            children: [
              TextField(
                decoration: InputDecoration(
                  labelText: context.tr('Buscar cliente'),
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
              ),
              ListTile(
                title: Text(context.tr('Venta sin cliente')),
                onTap: () => Navigator.pop(context, <String, dynamic>{}),
              ),
              Expanded(
                child: customers.isEmpty
                    ? Center(
                        child: Text(
                          context.tr('No hay clientes para esta búsqueda.'),
                        ),
                      )
                    : ListView.builder(
                        itemCount: customers.length,
                        itemBuilder: (context, index) {
                          final row = customers[index];
                          final supported = widget.register.supportsCustomer(
                            row,
                          );
                          return ListTile(
                            title: Text(row['name'] as String),
                            enabled: supported,
                            subtitle: supported
                                ? null
                                : Text(
                                    context.tr(
                                      'Tarifa o posición fiscal incompatible',
                                    ),
                                  ),
                            onTap: supported
                                ? () => Navigator.pop(context, row)
                                : null,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
