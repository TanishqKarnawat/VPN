/// Small shared widgets. Kept deliberately boring — the design system in
/// docs/DESIGN.md is mostly "no decoration, real information".
library;

import 'package:flutter/material.dart';

import 'theme.dart';

/// 8px status dot used next to latencies and connection state.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// Uppercase-muted section header ("NODES", "DIAGNOSTICS").
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
        child: Text(
          text.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall,
        ),
      );
}

/// Flat bordered container — the app's only "card". One level, no shadows.
///
/// Backed by a [Material] (not a bare Container): ListTiles inside panels
/// need a Material ancestor with a color, or every frame throws
/// "ListTile background color or ink splashes may be invisible".
class FlatPanel extends StatelessWidget {
  const FlatPanel({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outline),
      ),
      child: Padding(
        padding: padding ?? const EdgeInsets.all(16),
        child: child,
      ),
    );
  }
}

/// Monospace text for servers, ports, ms values, logs.
class MonoText extends StatelessWidget {
  const MonoText(this.text, {super.key, this.color, this.size = 13});

  final String text;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: monoStyle(
          color ?? Theme.of(context).colorScheme.onSurface,
          size: size,
        ),
      );
}

/// Latency → color: green fast, amber slow, red dead, muted untested.
Color latencyColor(BuildContext context, int? ms) {
  final scheme = Theme.of(context).colorScheme;
  final ok = scheme.brightness == Brightness.dark
      ? const Color(0xFF4EC98B)
      : const Color(0xFF1E7B4F);
  if (ms == null) return scheme.outline;
  if (ms < 0) return scheme.error;
  if (ms <= 200) return ok;
  if (ms <= 600) return scheme.primary;
  return scheme.error;
}

/// Formats byte counts: 1.2 KB / 345.6 MB / 2.1 GB.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

/// 01:23:45 style clock for uptime.
String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(h)}:${two(m)}:${two(s)}';
}
