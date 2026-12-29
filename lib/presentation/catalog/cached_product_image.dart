import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';

class CatalogImageScope extends InheritedWidget {
  const CatalogImageScope({
    super.key,
    required this.loader,
    required super.child,
  });
  final CatalogImageLoader? loader;
  static CatalogImageLoader? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CatalogImageScope>()?.loader;
  @override
  bool updateShouldNotify(CatalogImageScope oldWidget) =>
      oldWidget.loader != loader;
}

class CachedProductImage extends StatefulWidget {
  const CachedProductImage({
    super.key,
    required this.imageKey,
    required this.placeholder,
    this.priority = false,
  });
  final String imageKey;
  final Widget placeholder;
  final bool priority;
  @override
  State<CachedProductImage> createState() => _CachedProductImageState();
}

class _CachedProductImageState extends State<CachedProductImage> {
  CatalogImageLoader? _loader;
  Future<Uint8List?>? _image;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final loader = CatalogImageScope.of(context);
    if (!identical(loader, _loader) || _image == null) {
      _loader = loader;
      _image = loader?.load(widget.imageKey, priority: widget.priority);
    }
  }

  @override
  void didUpdateWidget(covariant CachedProductImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageKey != widget.imageKey ||
        oldWidget.priority != widget.priority) {
      _image = _loader?.load(widget.imageKey, priority: widget.priority);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    key: ValueKey(widget.imageKey),
    future: _image,
    builder: (context, snapshot) => snapshot.data == null
        ? widget.placeholder
        : Image.memory(
            snapshot.data!,
            fit: BoxFit.cover,
            cacheWidth: 256,
            frameBuilder: (_, child, frame, _) =>
                frame == null ? widget.placeholder : child,
            errorBuilder: (_, _, _) => widget.placeholder,
          ),
  );
}
