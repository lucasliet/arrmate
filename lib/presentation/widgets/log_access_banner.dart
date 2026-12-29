import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/extensions/context_extensions.dart';
import '../providers/log_access_provider.dart';
import '../screens/settings/widgets/log_access_sheet.dart';

/// Shows a [LogAccessStrip] above [child].
///
/// The app shell has one, and so does every route outside it but the player,
/// which shows the strip together with its controls.
class LogAccessBanner extends ConsumerWidget {
  /// Creates the banner.
  const LogAccessBanner({super.key, required this.child});

  /// Screen shown below the banner.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOpen = ref.watch(logAccessProvider.select((state) => state.isOpen));
    return Column(
      children: [
        const LogAccessStrip(),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: isOpen,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// Tells that the logs are open to the local network, with a button that closes
/// the access. Takes no space while the access is closed.
class LogAccessStrip extends ConsumerWidget {
  /// Creates the strip.
  const LogAccessStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expiresAt = ref.watch(
      logAccessProvider.select((state) => state.expiresAt),
    );
    if (expiresAt == null) return const SizedBox.shrink();
    final colors = context.colorScheme;
    return Material(
      color: colors.tertiaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.only(left: paddingMd, right: paddingSm),
          child: Row(
            children: [
              Icon(Icons.sensors, size: 20, color: colors.onTertiaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.l10n.logsAccessBanner(
                    formatLogAccessTime(context, expiresAt),
                  ),
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: colors.onTertiaryContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: ref.read(logAccessProvider.notifier).close,
                style: TextButton.styleFrom(
                  foregroundColor: colors.onTertiaryContainer,
                ),
                child: Text(context.l10n.logsAccessBannerClose),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
