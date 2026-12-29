import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/extensions/context_extensions.dart';
import '../providers/log_access_provider.dart';
import '../screens/settings/widgets/log_access_sheet.dart';

/// Shows above [child] that the logs are open to the local network, with a
/// button that closes the access.
///
/// The app shell has one, and so does every route outside it.
class LogAccessBanner extends ConsumerWidget {
  /// Creates the banner.
  const LogAccessBanner({super.key, required this.child});

  /// Screen shown below the banner.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expiresAt = ref.watch(
      logAccessProvider.select((state) => state.expiresAt),
    );
    return Column(
      children: [
        expiresAt == null
            ? const SizedBox.shrink()
            : _Banner(
                expiresAt: expiresAt,
                onClose: ref.read(logAccessProvider.notifier).close,
              ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: expiresAt != null,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.expiresAt, required this.onClose});

  final DateTime expiresAt;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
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
                onPressed: onClose,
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
