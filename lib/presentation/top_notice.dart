import 'dart:async';

import 'package:flutter/material.dart';

final _activeNotices = Expando<VoidCallback>();

void showTopNotice(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final theme = Theme.of(context);
  _activeNotices[overlay]?.call();
  late final Timer timer;
  final entry = OverlayEntry(
    builder: (context) => Positioned(
      top: 0,
      left: 16,
      right: 16,
      child: SafeArea(
        bottom: false,
        child: IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Material(
                  elevation: 4,
                  color: theme.colorScheme.inverseSurface,
                  borderRadius: BorderRadius.circular(12),
                  child: Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onInverseSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  void dismiss() {
    timer.cancel();
    entry.remove();
    entry.dispose();
    _activeNotices[overlay] = null;
  }

  overlay.insert(entry);
  timer = Timer(const Duration(seconds: 3), dismiss);
  _activeNotices[overlay] = dismiss;
}
