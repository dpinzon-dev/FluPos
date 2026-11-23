import 'package:flutter/material.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/presentation/app_theme.dart';

class LastScannedCard extends StatelessWidget {
  const LastScannedCard({super.key, required this.register});
  final Register register;

  Future<void> remove(BuildContext context, PosRecord product) async {
    final draft = register.activeOrder;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Eliminar producto')),
        content: Text(
          context
              .tr('¿Estás seguro de que deseas eliminar {product} del carrito?')
              .replaceFirst('{product}', product['display_name'] as String),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Eliminar')),
          ),
        ],
      ),
    );
    if (context.mounted &&
        confirmed == true &&
        identical(draft, register.activeOrder) &&
        register.canSell &&
        !register.saving) {
      register.removeProduct(product['id'] as int);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = register.lastScannedProduct;
    if (product == null) return const SizedBox.shrink();
    final id = product['id'] as int;
    final amount = number(register.cart[id]);
    final weighted = product['to_weight'] == true;
    final quantity = register.catalog!.formatInput(
      amount.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
    );
    final label = weighted
        ? '$quantity ${(product['uom_id'] as List?)?.last ?? ''}'
        : '×$quantity';
    final quote = register.lastScannedQuote;
    final colors = appAccent(context, AppAccent.cash);
    final error = Theme.of(context).colorScheme.error;
    final enabled = register.canSell && !register.saving && quote != null;
    final canStep = !weighted || weightInSaleUnit(product, 1000) != null;
    final minimum = weighted ? register.minimumWeight(id) : 1;
    return Material(
      color: colors.background,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.border, width: 2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Semantics(
        liveRegion: true,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: colors.foreground, fontSize: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: colors.foreground),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        product['display_name'] as String,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                if (quote != null) ...[
                  Text(
                    context
                        .tr('Precio unitario · {amount}')
                        .replaceFirst(
                          '{amount}',
                          register.money(
                            register.saleCatalog.priceWithTax(
                              product,
                              number(quote.lines.single['price_unit']),
                            ),
                          ),
                        ),
                  ),
                  Text(
                    '${context.tr('Total')} · ${register.money(quote.total)}',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ] else
                  Text(context.tr('No disponible')),
                Row(
                  children: [
                    IconButton(
                      tooltip: context.tr('Eliminar producto'),
                      color: error,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: register.canSell && !register.saving
                          ? () => remove(context, product)
                          : null,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: context.tr(
                        weighted ? 'Restar 1 kg' : 'Quitar una unidad',
                      ),
                      color: error,
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed:
                          enabled && canStep && amount > minimum + .000001
                          ? () => weighted
                                ? register.changeWeight(id, -1)
                                : register.quantity(id, -1)
                          : null,
                    ),
                    IconButton(
                      tooltip: context.tr(
                        weighted ? 'Sumar 1 kg' : 'Añadir una unidad',
                      ),
                      color: colors.foreground,
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: enabled && canStep
                          ? () => weighted
                                ? register.changeWeight(id, 1)
                                : register.quantity(id, 1)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
