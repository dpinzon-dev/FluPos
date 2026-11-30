import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/presentation/checkout/receipt_page.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/top_notice.dart';
import 'package:flu_pos/presentation/orders/refund_page.dart';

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
      showTopNotice(
        context,
        context.tr('No se pudo abrir Odoo en el navegador.'),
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
  late var orders = loadOrders();
  int? loadingOptions;

  Future<List<PosRecord>> loadOrders() async {
    if (widget.localOrder case final order?) {
      return [await widget.register.findRemoteOrder(order)];
    }
    return widget.register.recentOrders(ticket: widget.ticket);
  }

  void reloadOrders() {
    final pending = loadOrders();
    setState(() {
      orders = pending;
    });
  }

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
        showTopNotice(context, context.tr(_orderErrorMessage(error)));
      }
    }
  }

  Future<void> refund(PosRecord record) async {
    final id = record['id'] as int;
    if (refunding != null || loadingOptions != null) return;
    setState(() => loadingOptions = id);
    try {
      final original = await widget.register.refundOptions(id);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final quantities = await Navigator.of(context).push(
        MaterialPageRoute<Map<int, double>>(
          builder: (_) => RefundPage(
            catalog: widget.register.catalog!,
            original: original,
            money: widget.register.money,
            reference: record['name'] as String,
          ),
        ),
      );
      if (!mounted || quantities == null) return;
      setState(() => loadingOptions = null);
      final order = await widget.register.refundCash(id, quantities);
      if (!mounted) return;
      reloadOrders();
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
        showTopNotice(context, context.tr(_orderErrorMessage(error)));
      }
    } finally {
      if (mounted && loadingOptions == id) {
        setState(() => loadingOptions = null);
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
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            final error = snapshot.error!;
            if (!_isConnectionFailure(error)) {
              return Center(child: Text(context.tr(_orderErrorMessage(error))));
            }
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 48,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      context.tr(_orderErrorMessage(error)),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      context.tr('Revisa tu conexión e inténtalo de nuevo.'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: reloadOrders,
                      icon: const Icon(Icons.refresh),
                      label: Text(context.tr('Reintentar')),
                    ),
                  ],
                ),
              ),
            );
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
                        subtitle:
                            refunding == record['id'] ||
                                loadingOptions == record['id']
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
                                loadingOptions == null &&
                                !widget.register.sessionClosed &&
                                !widget.register.hasPendingRefund(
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

bool _isConnectionFailure(Object error) =>
    error is SocketException ||
    error is TimeoutException ||
    error is HttpException;

String _orderErrorMessage(Object error) => _isConnectionFailure(error)
    ? 'No conectado al servidor de Odoo.'
    : error is FormatException
    ? error.message
    : error.toString();
