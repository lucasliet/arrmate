import 'package:flutter/material.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../domain/models/models.dart';
import '../../../l10n/labels.dart';

/// An opaque background and a foreground readable on top of it.
typedef TorrentStatusColors = ({Color background, Color foreground});

/// Label with the state of a torrent, readable in every app theme.
class TorrentStatusBadge extends StatelessWidget {
  static final _schemes = <(Color, Brightness), ColorScheme>{};

  /// State named by the badge.
  final TorrentStatus status;

  /// Color the badge is tinted with.
  final Color hue;

  /// Whether to use the tighter layout of the torrent list.
  final bool isCompact;

  /// Creates a badge for [status] tinted with [hue].
  const TorrentStatusBadge({
    super.key,
    required this.status,
    required this.hue,
    this.isCompact = false,
  });

  /// Returns the pair of colors for [status], derived from the tones of [hue].
  ///
  /// Paused and unknown torrents stay neutral instead of taking the [hue].
  static TorrentStatusColors colorsOf(
    BuildContext context,
    TorrentStatus status,
    Color hue,
  ) {
    final theme = context.colorScheme;
    if (status.isPaused || status == TorrentStatus.unknown) {
      return (
        background: theme.surfaceContainerHighest,
        foreground: theme.onSurface,
      );
    }
    final tones = _schemes.putIfAbsent(
      (hue, theme.brightness),
      () => ColorScheme.fromSeed(seedColor: hue, brightness: theme.brightness),
    );
    return (
      background: tones.primaryContainer,
      foreground: tones.onPrimaryContainer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = colorsOf(context, status, hue);
    return Container(
      padding: isCompact
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status.localizedLabel(context.l10n).toUpperCase(),
        style: context.textTheme.labelSmall?.copyWith(
          color: colors.foreground,
          fontWeight: FontWeight.bold,
          fontSize: isCompact ? 10 : null,
        ),
      ),
    );
  }
}
