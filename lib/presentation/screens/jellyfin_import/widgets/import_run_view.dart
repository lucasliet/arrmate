import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../domain/models/models.dart';
import '../../../l10n/labels.dart';
import '../providers/jellyfin_import_provider.dart';
import '../providers/jellyfin_import_state.dart';
import 'import_item_title.dart';

/// Shows the progress of an import and, at the end, its summary.
class ImportRunView extends ConsumerWidget {
  /// Kind of item being imported.
  final JellyfinImportType type;

  /// The import under way or finished.
  final JellyfinImportRun run;

  /// Creates the view of [run].
  const ImportRunView({super.key, required this.type, required this.run});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = _orderedItems();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: run.isRunning
              ? _buildProgress(context)
              : _buildSummary(context),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => _buildItem(context, items[index]),
          ),
        ),
        if (!run.isRunning) _buildActions(context, ref),
      ],
    );
  }

  List<JellyfinImportCandidate> _orderedItems() {
    if (run.isRunning) return run.items;
    final failedItems = run.failedItems;
    return [
      ...failedItems,
      ...run.items.where((item) => !(run.results[item.id]?.hasFailed ?? false)),
    ];
  }

  Widget _buildProgress(BuildContext context) {
    final done = run.results.length;
    final total = run.items.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(context.l10n.jellyfinImportProgress(done, total)),
        LinearProgressIndicator(value: done / total),
      ],
    );
  }

  Widget _buildSummary(BuildContext context) {
    final l10n = context.l10n;
    final failedCount = run.failedItems.length;
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            l10n.jellyfinImportFinishedTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(l10n.jellyfinImportAddedCount(run.addedCount)),
          if (run.existingCount > 0)
            Text(
              l10n.jellyfinImportExistingCount(
                run.existingCount,
                type.target.label,
              ),
            ),
          if (failedCount > 0)
            Text(
              l10n.jellyfinImportFailedCount(failedCount),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, JellyfinImportCandidate candidate) {
    final result = run.results[candidate.id];
    final error = result?.error;
    return ListTile(
      key: ValueKey(candidate.id),
      leading: _buildStatusIcon(context, result),
      title: Text(importItemTitle(candidate.item)),
      subtitle: error == null
          ? null
          : Text(
              describeError(error, context.l10n),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
    );
  }

  Widget _buildStatusIcon(BuildContext context, JellyfinImportResult? result) {
    if (result == null) return const Icon(Icons.schedule);
    if (result.hasFailed) {
      return Icon(
        Icons.error_outline,
        color: Theme.of(context).colorScheme.error,
      );
    }
    return const Icon(Icons.check_circle, color: Colors.green);
  }

  Widget _buildActions(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(jellyfinImportProvider(type).notifier);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (run.failedItems.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: notifier.retryFailed,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.jellyfinImportRetry),
                ),
              FilledButton(
                onPressed: notifier.finish,
                child: Text(context.l10n.jellyfinImportDone),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
