import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/l10n/app_locale.dart';
import '../../../providers/log_access_provider.dart';

/// Formats the closing [time] of the log access in the clock of the device.
String formatLogAccessTime(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

/// Opens and closes the temporary log access and hands over its connection
/// data.
class LogAccessSheet extends ConsumerStatefulWidget {
  /// Creates the sheet.
  const LogAccessSheet({super.key});

  @override
  ConsumerState<LogAccessSheet> createState() => _LogAccessSheetState();
}

class _LogAccessSheetState extends ConsumerState<LogAccessSheet> {
  String? _copiedText;

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(logAccessProvider);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        paddingMd,
        paddingSm,
        paddingMd,
        paddingLg + context.padding.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHandle(),
          const SizedBox(height: paddingMd),
          Text(
            context.l10n.logsAccessTitle,
            style: context.textTheme.titleLarge,
          ),
          const SizedBox(height: paddingSm),
          ...access.isOpen ? _buildOpen(access) : _buildClosed(access),
        ],
      ),
    );
  }

  Widget _buildHandle() => Center(
    child: Container(
      width: 32,
      height: 4,
      decoration: BoxDecoration(
        color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );

  List<Widget> _buildClosed(LogAccessState access) {
    final l10n = context.l10n;
    final notice = access.notice;
    return [
      Text(l10n.logsAccessDescription(logAccessDuration.inMinutes)),
      const SizedBox(height: paddingMd),
      _Hint(icon: Icons.lock_outline, text: l10n.logsAccessPrivacy),
      const SizedBox(height: 12),
      _Hint(icon: Icons.light_mode_outlined, text: l10n.logsAccessKeepOpen),
      if (notice != null) ...[
        const SizedBox(height: paddingMd),
        _Notice(text: _noticeText(l10n, notice)),
      ],
      const SizedBox(height: paddingLg),
      FilledButton.icon(
        onPressed: access.isOpening
            ? null
            : ref.read(logAccessProvider.notifier).open,
        icon: const Icon(Icons.sensors),
        label: Text(l10n.logsAccessOpen),
      ),
    ];
  }

  List<Widget> _buildOpen(LogAccessState access) {
    final l10n = context.l10n;
    final configuration = access.clientConfiguration;
    return [
      Text(
        l10n.logsAccessOpenUntil(
          formatLogAccessTime(context, access.expiresAt!),
        ),
        style: context.textTheme.titleMedium?.copyWith(
          color: context.colorScheme.primary,
        ),
      ),
      const SizedBox(height: paddingSm),
      _buildValue(
        label: l10n.logsAccessAddress,
        value: '${access.endpoint}',
        copyTooltip: l10n.logsAccessCopyAddress,
      ),
      _buildValue(
        label: l10n.logsAccessToken,
        value: access.token!,
        copyTooltip: l10n.logsAccessCopyToken,
      ),
      const SizedBox(height: paddingSm),
      _Hint(icon: Icons.light_mode_outlined, text: l10n.logsAccessKeepOpen),
      const SizedBox(height: paddingLg),
      FilledButton.icon(
        onPressed: () => _copy(configuration),
        icon: Icon(_copyIcon(configuration)),
        label: Text(
          _copiedText == configuration
              ? l10n.logsAccessCopied
              : l10n.logsAccessCopyConfiguration,
        ),
      ),
      const SizedBox(height: paddingSm),
      OutlinedButton.icon(
        onPressed: ref.read(logAccessProvider.notifier).close,
        style: OutlinedButton.styleFrom(
          foregroundColor: context.colorScheme.error,
        ),
        icon: const Icon(Icons.sensors_off),
        label: Text(l10n.logsAccessClose),
      ),
    ];
  }

  Widget _buildValue({
    required String label,
    required String value,
    required String copyTooltip,
  }) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label, style: context.textTheme.labelMedium),
    subtitle: Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontFamily: 'monospace'),
    ),
    trailing: IconButton(
      icon: Icon(_copyIcon(value)),
      tooltip: copyTooltip,
      onPressed: () => _copy(value),
    ),
  );

  IconData _copyIcon(String text) =>
      _copiedText == text ? Icons.check : Icons.copy;

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _copiedText = text);
  }
}

String _noticeText(AppLocalizations l10n, LogAccessNotice notice) =>
    switch (notice) {
      LogAccessNotice.noLocalNetwork => l10n.logsAccessNoLocalNetwork,
      LogAccessNotice.expired => l10n.logsAccessExpired,
      LogAccessNotice.networkChanged => l10n.logsAccessNetworkChanged,
      LogAccessNotice.failed => l10n.logsAccessFailed,
    };

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: context.colorScheme.onSurfaceVariant),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          text,
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    ],
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(radiusSm),
    ),
    child: Row(
      children: [
        Icon(Icons.warning_amber_rounded, color: context.colorScheme.error),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: context.colorScheme.onErrorContainer),
          ),
        ),
      ],
    ),
  );
}
