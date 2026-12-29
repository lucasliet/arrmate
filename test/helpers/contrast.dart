import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Contrast WCAG AA asks of normal-sized text.
const minimumTextContrast = 4.5;

/// Every theme the app offers, light and dark.
final appThemes = [
  for (final scheme in AppColorScheme.values) ...[
    AppTheme.light(scheme),
    AppTheme.dark(scheme),
  ],
];

/// Returns the WCAG contrast ratio of two opaque colors.
double contrastRatio(Color a, Color b) {
  final luminances = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (luminances.last + 0.05) / (luminances.first + 0.05);
}
