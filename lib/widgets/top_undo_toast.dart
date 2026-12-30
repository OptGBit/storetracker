import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Displays a compact, theme-matched floating Undo toast at the top of the screen.
/// Returns a cancel function the caller should invoke in `dispose()`.
VoidCallback showTopUndoToast({
  required BuildContext context,
  required String message,
  required VoidCallback onUndo,
  IconData icon = Icons.undo_rounded,
  Duration duration = const Duration(seconds: 3),
}) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return () {};

  Timer? timer;
  OverlayEntry? entry;
  var dismissed = false;

  void dismiss() {
    if (dismissed) return;
    dismissed = true;
    timer?.cancel();
    timer = null;
    try {
      entry?.remove();
    } catch (_) {
      // Overlay may already be disposed during rapid navigation.
    }
    entry = null;
  }

  entry = OverlayEntry(
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Positioned(
        top: MediaQuery.of(ctx).padding.top + 12,
        left: 16,
        right: 16,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Material(
              color: cs.surfaceContainerHigh,
              elevation: 4,
              shadowColor: Colors.black.withValues(alpha: 0.25),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: cs.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        message,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurface,
                            ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () {
                        dismiss();
                        onUndo();
                      },
                      child: const Text('Undo'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  overlay.insert(entry!);
  timer = Timer(duration, dismiss);
  return dismiss;
}
