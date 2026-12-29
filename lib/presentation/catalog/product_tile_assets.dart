import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'cached_product_image.dart';

bool hasProductImage(Object? image) =>
    catalogImageKey(image) != null || (image is String && image.isNotEmpty);

const _placeholderColors = [
  Color(0xFFB76D91),
  Color(0xFF6A9DC5),
  Color(0xFF64A594),
  Color(0xFFD6AF63),
  Color(0xFF9981B5),
  Color(0xFFD08477),
  Color(0xFF7EA365),
  Color(0xFF6A9EAB),
];

Color productPlaceholderColor(String name, {int? productId, Object? colorHex}) {
  if (colorHex is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(colorHex)) {
    return Color(0xFF000000 | int.parse(colorHex.substring(1), radix: 16));
  }
  // A repeatable pseudo-random assignment, independent of frames and restarts.
  var seed = productId ?? 0;
  if (productId == null) {
    for (final code in name.trim().toLowerCase().codeUnits) {
      seed = ((seed * 31) + code) & 0x7FFFFFFF;
    }
  }
  final index =
      ((seed * 1103515245 + 12345) & 0x7FFFFFFF) % _placeholderColors.length;
  return _placeholderColors[index];
}

class ProductImagePlaceholder extends StatelessWidget {
  const ProductImagePlaceholder({
    super.key,
    required this.name,
    this.productId,
    this.colorHex,
  });

  final String name;
  final int? productId;
  final Object? colorHex;

  @override
  Widget build(BuildContext context) {
    final background = productPlaceholderColor(
      name,
      productId: productId,
      colorHex: colorHex,
    );
    final foreground = background.computeLuminance() > .179
        ? Colors.black
        : Colors.white;
    return ExcludeSemantics(
      child: ColoredBox(
        color: background,
        child: LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: const EdgeInsets.all(8),
            child: Center(
              child: RichText(
                textScaler: MediaQuery.textScalerOf(context),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  text: name,
                  style: TextStyle(
                    color: foreground,
                    fontSize: (constraints.biggest.shortestSide * .12).clamp(
                      11,
                      20,
                    ),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget productImage(
  Object? image, {
  bool showPlaceholder = true,
  bool priority = false,
  String? name,
  int? productId,
  Object? colorHex,
}) {
  final placeholder = showPlaceholder
      ? name != null && name.trim().isNotEmpty
            ? ProductImagePlaceholder(
                name: name,
                productId: productId,
                colorHex: colorHex,
              )
            : const Center(child: Icon(Icons.inventory_2_outlined, size: 28))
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
      frameBuilder: (_, child, frame, _) => frame == null ? placeholder : child,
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
    this.productId,
    this.colorHex,
  });

  final String name;
  final Object? image;
  final String? price;
  final String? stock;
  final String? cartQuantity;
  final bool weighted;
  final VoidCallback? onTap;
  final int? productId;
  final Object? colorHex;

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
                child: productImage(
                  image,
                  name: name,
                  productId: productId,
                  colorHex: colorHex,
                ),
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
