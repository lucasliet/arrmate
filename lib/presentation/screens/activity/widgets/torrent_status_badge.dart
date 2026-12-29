import 'package:flutter/material.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../domain/models/models.dart';
import '../../../l10n/labels.dart';

/// An opaque background and a foreground readable on top of it.
typedef TorrentStatusColors = ({Color background, Color foreground});

const _minimumTextContrast = 4.5;
const _lightnessStep = 0.01;

/// Returns [hue] on a faint tint of itself over [surface].
///
/// A [hue] that is already readable is used as it is. Otherwise only its
/// lightness changes, by the least that makes it readable.
TorrentStatusColors torrentStatusColors(Color hue, Color surface) {
  final background = Color.alphaBlend(hue.withValues(alpha: 0.1), surface);
  final isLight =
      ThemeData.estimateBrightnessForColor(background) == Brightness.light;
  final step = isLight ? -_lightnessStep : _lightnessStep;
  final base = HSLColor.fromColor(hue);
  var lightness = base.lightness;
  var foreground = hue;
  while (_contrast(foreground, background) < _minimumTextContrast &&
      lightness > 0 &&
      lightness < 1) {
    lightness = (lightness + step).clamp(0.0, 1.0);
    foreground = base.withLightness(lightness).toColor();
  }
  return (background: background, foreground: foreground);
}

double _contrast(Color a, Color b) {
  final luminanceA = a.computeLuminance();
  final luminanceB = b.computeLuminance();
  return luminanceA > luminanceB
      ? (luminanceA + 0.05) / (luminanceB + 0.05)
      : (luminanceB + 0.05) / (luminanceA + 0.05);
}

/// Label with the state of a torrent.
class TorrentStatusBadge extends StatelessWidget {
  /// State named by the badge.
  final TorrentStatus status;

  /// Background and text colors of the badge.
  final TorrentStatusColors colors;

  /// Whether to use the tighter layout of the torrent list.
  final bool isCompact;

  /// Creates a badge for [status].
  const TorrentStatusBadge({
    super.key,
    required this.status,
    required this.colors,
    this.isCompact = false,
  });

  @override
  Widget build(BuildContext context) {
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
