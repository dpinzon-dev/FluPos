import 'package:flutter/material.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/sale_reconciliation.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/top_notice.dart';

class PendingUploadsPage extends StatelessWidget {
  const PendingUploadsPage({
    super.key,
    required this.register,
    required this.onViewReceipt,
  });

  final Register register;
  final ValueChanged<PosRecord> onViewReceipt;

  Future<void> _discard(
    BuildContext context,
    String uuid,
    String ticket,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('Descartar sincronización')),
        content: Text(
          dialog
              .tr(
                'Se detendrán los reintentos de {ticket}. El ticket seguirá en Pedidos. Si Odoo ya recibió el pedido, seguirá allí.',
              )
              .replaceFirst('{ticket}', ticket),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.tr('Volver')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr('Descartar sincronización')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final discarded = await register.discardPendingUpload(uuid);
      if (!context.mounted) return;
      showTopNotice(
        context,
        context.tr(
          discarded
              ? Register.uploadDiscardedNotice
              : 'Este envío ya no está pendiente.',
        ),
      );
    } catch (error) {
      if (context.mounted) showTopNotice(context, context.tr(error.toString()));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: register,
    builder: (context, _) {
      final pending = register.pendingUploads.toList();
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('Envíos pendientes'))),
        body: Column(
          children: [
            if (register.busy) const LinearProgressIndicator(minHeight: 2),
            if (pending.isNotEmpty && !register.canDiscardUpload)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  context.tr(
                    'Espera a que termine la operación para descartar un envío.',
                  ),
                ),
              ),
            Expanded(
              child: pending.isEmpty
                  ? Center(child: Text(context.tr('No hay envíos pendientes.')))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: pending.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, index) =>
                          _ticket(context, pending[index]),
                    ),
            ),
          ],
        ),
      );
    },
  );

  Widget _ticket(BuildContext context, PosRecord row) {
    final order = row['order'] as PosRecord;
    final uuid = row['uuid'] as String;
    final ticket = order['receipt_local_code'] as String? ?? uuid;
    final amount = register.money(
      number(order['amount_paid'] ?? order['amount_total']),
    );
    final localizations = MaterialLocalizations.of(context);
    final date = DateTime.tryParse("${row['date']}Z")?.toLocal();
    final type = order['flu_refund_of'] == null ? 'Venta' : 'Devolución';
    final state = needsReconciliation(row)
        ? 'Por conciliar'
        : row['blocked'] == 1
        ? 'Revisar'
        : 'Pendiente';
    return Card.outlined(
      child: ExpansionTile(
        key: PageStorageKey(uuid),
        title: Text(ticket),
        subtitle: Text(
          [
            '${context.tr(type)} · ${context.tr(state)} · $amount',
            if (date != null)
              '${localizations.formatShortDate(date)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
          ].join('\n'),
        ),
        children: [
          if (row['error'] case final String error)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(context.tr(error)),
            ),
          for (final command in order['lines'] as List)
            ListTile(
              dense: true,
              title: Text(
                "${command[2]['qty']} × ${command[2]['full_product_name']}",
              ),
            ),
          OverflowBar(
            alignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => onViewReceipt(order),
                child: Text(context.tr('Ver e imprimir recibo')),
              ),
              TextButton(
                onPressed: register.canDiscardUpload
                    ? () => _discard(context, uuid, ticket)
                    : null,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: Text(context.tr('Descartar sincronización')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
