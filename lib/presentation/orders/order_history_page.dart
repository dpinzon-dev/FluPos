import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/checkout/receipt_page.dart';
import 'package:flu_pos/presentation/app_language.dart';

Future<void> openOdoo(
  BuildContext context,
  Register register,
  String path,
) async {
  final url = '${register.profile!['url']}$path';
  try {
    await const MethodChannel(
      'flupos/device',
    ).invokeMethod<void>('open', {'url': url});
  } on PlatformException {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('No se pudo abrir Odoo en el navegador.')),
        ),
      );
    }
  }
}

class OrderHistoryPage extends StatefulWidget {
  const OrderHistoryPage({
    super.key,
    required this.register,
    this.ticket,
    this.localOrder,
  });
  final Register register;
  final String? ticket;
  final PosRecord? localOrder;
  @override
  State<OrderHistoryPage> createState() => _OrderHistoryPageState();
}

class _OrderHistoryPageState extends State<OrderHistoryPage> {
  late final orders = Future.sync(() async {
    if (widget.localOrder case final order?) {
      return [await widget.register.findRemoteOrder(order)];
    }
    return widget.register.recentOrders(ticket: widget.ticket);
  });
  late final refundAccess = widget.register.canRefund().then(
    (allowed) => allowed,
    onError: (Object _) => false,
  );
  int? get refunding => widget.register.refundingOrderId;

  Future<void> preview(PosRecord record) async {
    try {
      final order = await widget.register.remoteReceipt(record);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReceiptPage(
            catalog: widget.register.catalog!,
            order: order,
            reference: record['name'] as String,
            printer: widget.register.printer,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.tr(error.toString()))));
      }
    }
  }

  Future<void> refund(PosRecord record) async {
    final id = record['id'] as int;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Reembolsar en efectivo')),
        content: Text(
          context
              .tr('¿Confirmas la devolución completa de {amount} para {order}?')
              .replaceFirst(
                '{amount}',
                widget.register.money(number(record['amount_paid'])),
              )
              .replaceFirst('{order}', record['name'] as String),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Registrar devolución')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    if (refunding != null) return;
    try {
      final order = await widget.register.refundCash(id);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReceiptPage(
            catalog: widget.register.catalog!,
            order: order,
            printer: widget.register.printer,
            preparePrint: widget.register.ticketForPrint,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.tr(error.toString()))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Pedidos recientes de Odoo'))),
    body: ListenableBuilder(
      listenable: widget.register,
      builder: (context, _) => FutureBuilder<List<PosRecord>>(
        future: orders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(context.tr(snapshot.error.toString())));
          }
          final records = snapshot.data;
          if (records == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (records.isEmpty) {
            return Center(
              child: Text(
                context.tr(
                  widget.ticket == null
                      ? 'No hay pedidos pagados en esta caja.'
                      : 'No hay tickets de Odoo que coincidan.',
                ),
              ),
            );
          }
          return ListView.builder(
            itemCount: records.length,
            itemBuilder: (context, index) {
              final record = records[index];
              final move = relation(record['account_move']);
              final status = widget.register.refundStatus(record['id'] as int);
              return ExpansionTile(
                initiallyExpanded:
                    widget.localOrder != null || records.length == 1,
                title: Text(record['name'] as String),
                subtitle: Text(
                  [
                    "${record['date_order']} · ${widget.register.money(number(record['amount_total']))}",
                    if (status != null) context.tr(status),
                  ].join('\n'),
                ),
                children: [
                  ListTile(
                    leading: const Icon(Icons.print_outlined),
                    title: Text(context.tr('Ver e imprimir recibo')),
                    onTap: () => preview(record),
                  ),
                  if (move != null)
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(context.tr('Abrir factura en Odoo')),
                      onTap: () => openOdoo(
                        context,
                        widget.register,
                        '/odoo/invoices/$move',
                      ),
                    ),
                  if (refunding == record['id'] ||
                      (move == null && record['has_refundable_lines'] == true))
                    FutureBuilder<bool>(
                      future: refundAccess,
                      builder: (context, access) => ListTile(
                        leading: const Icon(Icons.payments_outlined),
                        title: Text(context.tr('Reembolsar en efectivo')),
                        subtitle: refunding == record['id']
                            ? const LinearProgressIndicator()
                            : access.connectionState != ConnectionState.done
                            ? Text(context.tr('Comprobando permisos…'))
                            : access.data != true
                            ? Text(
                                context.tr(
                                  'Odoo no confirmó permiso para reembolsar',
                                ),
                              )
                            : null,
                        onTap:
                            refunding == null &&
                                !widget.register.sessionClosed &&
                                !widget.register.hasRefund(
                                  record['id'] as int,
                                ) &&
                                access.data == true
                            ? () => refund(record)
                            : null,
                      ),
                    ),
                  if (number(record['amount_total']) > 0)
                    ListTile(
                      leading: const Icon(Icons.undo),
                      title: Text(context.tr('Gestionar devolución en Odoo')),
                      onTap: () => openOdoo(
                        context,
                        widget.register,
                        "/web#id=${record['id']}&model=pos.order&view_type=form",
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}
