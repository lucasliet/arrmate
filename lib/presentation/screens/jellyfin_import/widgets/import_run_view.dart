import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/utils/jellyfin_import_paths.dart';
import '../../../../domain/models/models.dart';
import '../../../l10n/labels.dart';
import '../../../providers/instances_provider.dart';
import '../providers/jellyfin_import_provider.dart';
import '../providers/jellyfin_import_state.dart';
import 'import_item_title.dart';
import 'root_mapping_dialog.dart';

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
    final isTargetConfigured = ref.watch(
      instancesByTypeProvider(type.target).select(
        (instances) =>
            instances.any((instance) => instance.id == run.target.id),
      ),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: run.isRunning
              ? _buildProgress(context)
              : _buildSummary(context, isTargetConfigured),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => _buildItem(context, items[index]),
          ),
        ),
        if (!run.isRunning) _buildActions(context, ref, isTargetConfigured),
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

  Widget _buildRoute(BuildContext context) => Text(
    context.l10n.jellyfinImportRoute(run.source.label, run.target.label),
  );

  Widget _buildProgress(BuildContext context) {
    final done = run.results.length;
    final total = run.items.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(context.l10n.jellyfinImportProgress(done, total)),
        _buildRoute(context),
        LinearProgressIndicator(value: done / total),
      ],
    );
  }

  Widget _buildSummary(BuildContext context, bool isTargetConfigured) {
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
          _buildRoute(context),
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
          if (failedCount > 0 && !isTargetConfigured)
            Text(l10n.jellyfinImportTargetRemoved(run.target.label)),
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

  Widget _buildActions(
    BuildContext context,
    WidgetRef ref,
    bool isTargetConfigured,
  ) {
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
              if (isTargetConfigured &&
                  run.failedItems.any(
                    (item) =>
                        run.results[item.id]?.error ==
                            JellyfinLinkFailure.inaccessible ||
                        run.results[item.id]?.error ==
                            JellyfinLinkFailure.invalidPath ||
                        run.results[item.id]?.error ==
                            JellyfinLinkFailure.mappingUnavailable,
                  ))
                OutlinedButton.icon(
                  onPressed: () {
                    final items = run.failedItems
                        .where(
                          (item) =>
                              run.results[item.id]?.error ==
                                  JellyfinLinkFailure.inaccessible ||
                              run.results[item.id]?.error ==
                                  JellyfinLinkFailure.invalidPath ||
                              run.results[item.id]?.error ==
                                  JellyfinLinkFailure.mappingUnavailable,
                        )
                        .toList();
                    final service = ref.read(
                      jellyfinImportServiceProvider(run.source),
                    );
                    editJellyfinRootMapping(
                      context,
                      run.source,
                      run.target,
                      run.options.rootFolderPath,
                      sourceExample: items
                          .map(
                            (c) =>
                                c.item.path ??
                                c.item.mediaSources.firstOrNull?.path,
                          )
                          .nonNulls
                          .firstOrNull,
                      discoverSourceRoot: () async => knownJellyfinImportRoot(
                        items,
                        await service.getImportLibraryRoots(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.folder_open),
                  label: Text(context.l10n.jellyfinImportMapping),
                ),
              if (run.failedItems.isNotEmpty && isTargetConfigured)
                OutlinedButton.icon(
                  onPressed: notifier.retryFailed,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.jellyfinImportRetry),
                ),
              FilledButton(
                onPressed: () {
                  notifier.finish();
                  context.go(
                    type == JellyfinImportType.movie ? '/movies' : '/series',
                  );
                },
                child: Text(context.l10n.jellyfinImportDone),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
