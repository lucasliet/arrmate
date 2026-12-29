import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../providers/log_access_provider.dart';
import 'log_access_sheet.dart';

/// Opens the temporary log access controls and shows whether it is open.
class LogAccessButton extends ConsumerWidget {
  /// Creates the button.
  const LogAccessButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expiresAt = ref.watch(
      logAccessProvider.select((state) => state.expiresAt),
    );
    final colors = context.colorScheme;
    return FloatingActionButton.extended(
      onPressed: () => context.showBottomSheet<void>(const LogAccessSheet()),
      backgroundColor: expiresAt == null ? null : colors.tertiaryContainer,
      foregroundColor: expiresAt == null ? null : colors.onTertiaryContainer,
      icon: Icon(expiresAt == null ? Icons.lan_outlined : Icons.sensors),
      label: Text(
        expiresAt == null
            ? context.l10n.logsAccessButton
            : context.l10n.logsAccessButtonOpen(
                formatLogAccessTime(context, expiresAt),
              ),
      ),
    );
  }
}
