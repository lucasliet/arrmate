import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/extensions/context_extensions.dart';
import '../../../core/platform/platform_capabilities.dart';
import '../../../core/services/assistant_apple_intelligence_service.dart';
import '../../../core/services/assistant_model_service.dart';
import '../../../core/utils/formatters.dart';
import '../../adaptive/content_layout.dart';
import '../../l10n/core_labels.dart';
import '../../l10n/error_messages.dart';
import '../../providers/assistant_provider.dart';
import '../../widgets/app_alert_dialog.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(assistantProvider);
    final notifier = ref.read(assistantProvider.notifier);

    ref.listen<AssistantState>(assistantProvider, (prev, next) {
      if (prev?.isDownloading != next.isDownloading && next.isDownloading) {
        _showDownloadDialog(context);
      }

      if (next.messages.length != prev?.messages.length) {
        _scrollToBottom();
      }
    });

    return AdaptiveLayout(
      builder: (context) {
        final layout = ContentLayout.of(context);
        return Scaffold(
          appBar: AppBar(
            title: Text(context.l10n.assistantTitle),
            toolbarHeight: layout.hasWideSections ? 88 : null,
            titleSpacing: layout.hasWideSections ? 32 : null,
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ContentLayout.maximumAssistantWidth,
              ),
              child: SafeArea(
                top: false,
                child: state.isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : Column(
                        children: [
                          _buildModelSelector(context, notifier, state),
                          const Divider(height: 1),
                          Expanded(child: _messages(state)),
                          if (state.localizedError(context.l10n) != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.errorContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        state.localizedError(context.l10n)!,
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onErrorContainer,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          _input(notifier, state),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildModelSelector(
    BuildContext context,
    AssistantNotifier notifier,
    AssistantState state,
  ) {
    final theme = Theme.of(context);
    final hasModel = state.hasModel;
    final runtime = ref
        .watch(platformCapabilitiesProvider)
        .localAssistantRuntime;
    final showLocalAssistantOptions = runtime == LocalAssistantRuntime.liteRt;
    final showAppleIntelligence =
        runtime == LocalAssistantRuntime.appleIntelligence;
    final l10n = context.l10n;
    final appleIntelligenceReason = state.appleIntelligenceAvailability
        ?.localizedUnavailableReason(l10n);
    final title = switch (state.mode) {
      AssistantModelMode.online => l10n.assistantCloud,
      AssistantModelMode.local =>
        state.selectedModel?.label ?? l10n.assistantNoLocalModel,
      AssistantModelMode.appleIntelligence => 'Apple Intelligence',
    };
    final subtitle = switch (state.mode) {
      AssistantModelMode.online => l10n.assistantOnlineModel,
      AssistantModelMode.appleIntelligence =>
        appleIntelligenceReason ?? l10n.assistantOnDeviceModel,
      AssistantModelMode.local when hasModel => _formatModelSize(
        state.selectedModel!.sizeBytes,
      ),
      AssistantModelMode.local when showLocalAssistantOptions =>
        l10n.assistantUseCloudOrLocal,
      AssistantModelMode.local => l10n.assistantUseCloud,
    };
    final icon = switch (state.mode) {
      AssistantModelMode.online => Icons.cloud_outlined,
      AssistantModelMode.appleIntelligence => Icons.apple,
      AssistantModelMode.local when hasModel => Icons.smart_toy,
      AssistantModelMode.local => Icons.smart_toy_outlined,
    };

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              icon,
              color: hasModel ? theme.colorScheme.primary : null,
            ),
            title: Text(title, style: theme.textTheme.titleSmall),
            subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
            trailing: PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'online') {
                  notifier.useOnlineMode();
                } else if (value == 'apple_intelligence') {
                  notifier.useAppleIntelligence();
                } else if (value == 'download') {
                  _showCatalog(context, notifier, state);
                } else if (value == 'import') {
                  notifier.importModel();
                } else if (value == 'switch') {
                  _showInstalled(context, notifier, state);
                }
              },
              itemBuilder: (context) {
                final items = [
                  PopupMenuItem(
                    value: 'online',
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_outlined),
                        const SizedBox(width: 12),
                        Text(l10n.assistantCloud),
                      ],
                    ),
                  ),
                ];

                if (showAppleIntelligence) {
                  items.add(
                    PopupMenuItem(
                      value: 'apple_intelligence',
                      child: Row(
                        children: [
                          const Icon(Icons.apple),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Apple Intelligence'),
                                if (appleIntelligenceReason != null)
                                  Text(
                                    appleIntelligenceReason,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                if (showLocalAssistantOptions) {
                  items.addAll([
                    PopupMenuItem(
                      value: 'download',
                      child: Row(
                        children: [
                          const Icon(Icons.download),
                          const SizedBox(width: 12),
                          Text(l10n.releasesDownload),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'import',
                      child: Row(
                        children: [
                          const Icon(Icons.upload_file),
                          const SizedBox(width: 12),
                          Text(l10n.commonImport),
                        ],
                      ),
                    ),
                  ]);

                  if (state.installedModels.isNotEmpty) {
                    items.add(
                      PopupMenuItem(
                        value: 'switch',
                        child: Row(
                          children: [
                            const Icon(Icons.swap_horiz),
                            const SizedBox(width: 12),
                            Text(l10n.assistantLocalModels),
                          ],
                        ),
                      ),
                    );
                  }
                }

                return items;
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _messages(AssistantState state) {
    if (state.messages.isEmpty && !state.isGenerating) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              state.hasModel
                  ? context.l10n.assistantEmptyPrompt
                  : context.l10n.assistantSelectModelFirst,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final messageWidth = math.min(
          ContentLayout.maximumMessageWidth,
          (constraints.maxWidth - 32) * 0.8,
        );
        return ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.all(16),
          itemCount: state.messages.length + (state.isGenerating ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == state.messages.length) {
              return Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(14),
                  constraints: BoxConstraints(maxWidth: messageWidth),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.l10n.assistantPreparingReply),
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                  ),
                ),
              );
            }
            final m = state.messages[index];
            final isUser = m.role == AssistantMessageRole.user;
            final theme = Theme.of(context);

            return Align(
              alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                constraints: BoxConstraints(maxWidth: messageWidth),
                decoration: BoxDecoration(
                  color: isUser
                      ? theme.colorScheme.primary
                      : theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: isUser
                    ? Text(
                        m.content,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onPrimary,
                        ),
                      )
                    : GptMarkdown(
                        m.content,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                        onLinkTap: (url, _) => _openAssistantLink(context, url),
                      ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _input(AssistantNotifier notifier, AssistantState state) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.send,
              decoration: InputDecoration(
                hintText: context.l10n.assistantInputHint,
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(24)),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              onSubmitted: (_) => _sendMessage(notifier, state),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            icon: state.isGenerating
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.send),
            onPressed: state.isGenerating || !state.hasModel
                ? null
                : () => _sendMessage(notifier, state),
          ),
        ],
      ),
    );
  }

  void _sendMessage(AssistantNotifier notifier, AssistantState state) {
    if (state.isGenerating || !state.hasModel) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    notifier.sendMessage(text);
  }

  Future<void> _openAssistantLink(BuildContext context, String url) async {
    final l10n = context.l10n;
    String? failure;
    try {
      final uri = Uri.parse(url);
      if (uri.scheme != 'https') {
        failure = l10n.assistantOnlyHttpsLinks;
      } else if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        failure = l10n.assistantLinkNotOpened;
      }
    } catch (error) {
      failure = describeError(error, l10n);
    }
    if (failure == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.assistantOpenLinkFailed(failure))),
    );
  }

  void _showDownloadDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _DownloadProgressDialog(),
    );
  }

  void _showCatalog(
    BuildContext context,
    AssistantNotifier notifier,
    AssistantState state,
  ) {
    final theme = Theme.of(context);

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                context.l10n.assistantDownloadModel,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  ...state.catalog.map((m) {
                    final isInstalled = state.installedModels.any(
                      (installed) => installed.source == m.id,
                    );

                    return ListTile(
                      leading: Icon(
                        isInstalled ? Icons.check_circle : Icons.download,
                        color: isInstalled ? theme.colorScheme.primary : null,
                      ),
                      title: Text(m.title),
                      subtitle: Text(m.description),
                      trailing: isInstalled
                          ? Text(
                              context.l10n.assistantInstalled,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            )
                          : null,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        notifier.downloadModel(m);
                      },
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  void _showInstalled(
    BuildContext context,
    AssistantNotifier notifier,
    AssistantState state,
  ) {
    final theme = Theme.of(context);

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                context.l10n.assistantSwitchModel,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  ...state.installedModels.map((m) {
                    final isSelected = m.id == state.selectedModelId;

                    return ListTile(
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: isSelected ? theme.colorScheme.primary : null,
                      ),
                      title: Text(m.label),
                      subtitle: Text(_formatModelSize(m.sizeBytes)),
                      trailing: IconButton(
                        icon: Icon(
                          Icons.delete_outline,
                          color: theme.colorScheme.error,
                        ),
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          _confirmDelete(context, notifier, m);
                        },
                      ),
                      onTap: isSelected
                          ? null
                          : () {
                              Navigator.pop(sheetContext);
                              notifier.selectModel(m.id);
                            },
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  String _formatModelSize(int bytes) {
    return formatBytes(bytes);
  }

  void _confirmDelete(
    BuildContext context,
    AssistantNotifier notifier,
    AssistantInstalledModel model,
  ) {
    showDialog(
      context: context,
      builder: (context) => AppAlertDialog(
        title: Text(context.l10n.assistantDeleteModelTitle),
        content: Text(context.l10n.assistantDeleteModelContent(model.label)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              notifier.deleteModel(model.id);
            },
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );
  }
}

class _DownloadProgressDialog extends ConsumerStatefulWidget {
  const _DownloadProgressDialog();

  @override
  ConsumerState<_DownloadProgressDialog> createState() =>
      _DownloadProgressDialogState();
}

class _DownloadProgressDialogState
    extends ConsumerState<_DownloadProgressDialog> {
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(assistantProvider);
    final notifier = ref.read(assistantProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    ref.listen<AssistantState>(assistantProvider, (prev, next) {
      if (prev?.isDownloading == true && !next.isDownloading) {
        if (mounted) {
          Navigator.of(context).pop();
        }
      }
    });

    return PopScope(
      canPop: state.localizedError(context.l10n) != null,
      child: AppAlertDialog(
        title: Text(
          context.l10n.assistantDownloadingModel,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: state.downloadProgress > 0
                  ? state.downloadProgress / 100
                  : null,
              backgroundColor: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
              minHeight: 6,
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                state.downloadProgress > 0
                    ? '${state.downloadProgress.toStringAsFixed(1)}%'
                    : context.l10n.assistantStartingDownload,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (state.localizedError(context.l10n) != null) ...[
              const SizedBox(height: 12),
              Text(
                state.localizedError(context.l10n)!,
                style: TextStyle(color: colorScheme.error),
              ),
            ],
          ],
        ),
        actions: [
          if (state.localizedError(context.l10n) != null)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.l10n.commonOk),
            )
          else
            TextButton(
              onPressed: () {
                notifier.cancelDownload();
                Navigator.of(context).pop();
              },
              child: Text(context.l10n.commonCancel),
            ),
        ],
      ),
    );
  }
}
