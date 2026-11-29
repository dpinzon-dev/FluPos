import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'cached_product_image.dart';

bool hasProductImage(Object? image) =>
    catalogImageKey(image) != null || (image is String && image.isNotEmpty);

Widget productImage(
  Object? image, {
  bool showPlaceholder = true,
  bool priority = false,
}) {
  final placeholder = showPlaceholder
      ? const Center(child: Icon(Icons.inventory_2_outlined, size: 28))
      : const SizedBox.shrink();
  final key = catalogImageKey(image);
  if (key != null) {
    return CachedProductImage(
      imageKey: key,
      placeholder: placeholder,
      priority: priority,
    );
  }
  if (image is! String || image.isEmpty) return placeholder;
  try {
    return Image.memory(
      base64Decode(image),
      fit: BoxFit.cover,
      cacheWidth: 256,
      errorBuilder: (_, _, _) => placeholder,
    );
  } on FormatException {
    return placeholder;
  }
}

class ProductTile extends StatelessWidget {
  const ProductTile({
    super.key,
    required this.name,
    required this.image,
    required this.price,
    required this.stock,
    required this.cartQuantity,
    required this.weighted,
    required this.onTap,
  });

  final String name;
  final Object? image;
  final String? price;
  final String? stock;
  final String? cartQuantity;
  final bool weighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inCart = cartQuantity != null;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: inCart ? colors.primary : colors.outline,
          width: inCart ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 32,
              child: ColoredBox(
                color: colors.surfaceContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      if (stock != null)
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _ImageLabel(
                              label: 'Stock $stock',
                              background: colors.inverseSurface,
                              foreground: colors.onInverseSurface,
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (inCart) ...[
                        const SizedBox(width: 4),
                        if (weighted)
                          Icon(
                            Icons.circle,
                            size: 10,
                            color: colors.primary,
                            semanticLabel: context.tr('Agregado al carrito'),
                          )
                        else
                          _ImageLabel(
                            label: cartQuantity!,
                            background: colors.primary,
                            foreground: colors.onPrimary,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: colors.surfaceContainerHighest,
                child: productImage(image),
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    price ?? context.tr('No disponible'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: price == null
                          ? colors.onSurfaceVariant
                          : colors.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageLabel extends StatelessWidget {
  const _ImageLabel({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: foreground.withValues(alpha: .6)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
  );
}

// Odoo 19's $o-colors palette. The POS uses index 0 for no color.
const _odooCategoryColors = <Color?>[
  null,
  Color(0xFFEE2D2D),
  Color(0xFFDC8534),
  Color(0xFFE8BB1D),
  Color(0xFF5794DD),
  Color(0xFF9F628F),
  Color(0xFFDB8865),
  Color(0xFF41A9A2),
  Color(0xFF304BE0),
  Color(0xFFEE2F8A),
  Color(0xFF61C36E),
  Color(0xFF9872E6),
];

Color? categoryColor(Object? index) =>
    index is int && index >= 0 && index < _odooCategoryColors.length
    ? _odooCategoryColors[index]
    : null;
