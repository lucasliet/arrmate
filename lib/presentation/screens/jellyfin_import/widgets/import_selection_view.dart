import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/utils/jellyfin_import_paths.dart';
import '../../../../domain/models/models.dart';
import '../../../l10n/labels.dart';
import '../../../providers/instances_provider.dart';
import '../../../shared/providers/formatted_options_provider.dart';
import '../../../widgets/common_widgets.dart';
import '../../../widgets/instance_selector.dart';
import '../providers/jellyfin_import_provider.dart';
import '../providers/jellyfin_import_state.dart';
import 'import_item_title.dart';
import 'import_options_card.dart';
import 'root_mapping_dialog.dart';

/// Lets the user choose the items and the settings of an import.
class ImportSelectionView extends ConsumerStatefulWidget {
  /// Kind of item being imported.
  final JellyfinImportType type;

  /// Creates the selection step for [type].
  const ImportSelectionView({super.key, required this.type});

  @override
  ConsumerState<ImportSelectionView> createState() =>
      _ImportSelectionViewState();
}

class _ImportSelectionViewState extends ConsumerState<ImportSelectionView> {
  int? _qualityProfileId;
  String? _rootFolderPath;
  bool _monitored = false;
  bool _showsExcluded = false;

  JellyfinImportType get _type => widget.type;

  String get _serviceName => _type.target.label;

  JellyfinImportNotifier get _notifier =>
      ref.read(jellyfinImportProvider(_type).notifier);

  AutoDisposeFutureProvider<List<QualityProfile>> get _profilesProvider =>
      _type == JellyfinImportType.movie
      ? movieQualityProfilesProvider
      : seriesQualityProfilesProvider;

  AutoDisposeFutureProvider<List<RootFolder>> get _foldersProvider =>
      _type == JellyfinImportType.movie
      ? movieRootFoldersProvider
      : seriesRootFoldersProvider;

  void _reloadOptions() => ref
    ..invalidate(_profilesProvider)
    ..invalidate(_foldersProvider);

  void _resetOptions() => setState(() {
    _qualityProfileId = null;
    _rootFolderPath = null;
    _monitored = false;
  });

  @override
  Widget build(BuildContext context) {
    ref.listen(
      currentInstanceProvider(_type.target).select((instance) => instance?.id),
      (_, _) => _resetOptions(),
    );
    ref.listen(
      currentJellyfinInstanceProvider.select((instance) => instance?.id),
      (_, _) => _resetOptions(),
    );
    final state = ref.watch(jellyfinImportProvider(_type));
    final qualityProfiles = ref.watch(_profilesProvider).unwrapPrevious();
    final rootFolders = ref.watch(_foldersProvider).unwrapPrevious();
    final defaults = ref
        .watch(jellyfinImportDefaultsProvider(_type))
        .unwrapPrevious()
        .valueOrNull;
    final qualityProfileId = defaults == null
        ? null
        : _firstAvailable(_idsOf(qualityProfiles.valueOrNull), [
            _qualityProfileId,
            defaults.qualityProfileId,
          ]);
    final rootFolderPath = defaults == null
        ? null
        : _firstAvailable(_pathsOf(rootFolders.valueOrNull), [
            _rootFolderPath,
            defaults.rootFolderPath,
          ]);
    // Resolve each field independently, but require both before any write.
    final options = qualityProfileId == null || rootFolderPath == null
        ? null
        : JellyfinImportOptions(
            qualityProfileId: qualityProfileId,
            rootFolderPath: rootFolderPath,
            monitored: _monitored,
          );

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                sliver: SliverList.list(
                  children: [
                    _buildRoute(context),
                    _buildOptions(
                      context,
                      qualityProfiles,
                      rootFolders,
                      qualityProfileId,
                      rootFolderPath,
                    ),
                    _buildScanStatus(context, state),
                  ],
                ),
              ),
              if (state.excluded.isNotEmpty) ...[
                SliverToBoxAdapter(child: _buildExcludedHeader(context, state)),
                if (_showsExcluded)
                  SliverList.builder(
                    itemCount: state.excluded.length,
                    itemBuilder: (context, index) =>
                        _buildExcluded(context, state.excluded[index]),
                  ),
              ],
              if (state.candidates.isNotEmpty) ...[
                SliverToBoxAdapter(child: _buildSelectAll(context, state)),
                SliverList.builder(
                  itemCount: state.candidates.length,
                  itemBuilder: (context, index) =>
                      _buildCandidate(state, state.candidates[index]),
                ),
              ] else if (state.isScanComplete)
                SliverToBoxAdapter(child: _buildEmpty(context, state)),
            ],
          ),
        ),
        _buildSubmitBar(context, state, options),
      ],
    );
  }

  List<int> _idsOf(List<QualityProfile>? profiles) => [
    for (final profile in profiles ?? const <QualityProfile>[]) profile.id,
  ];

  List<String> _pathsOf(List<RootFolder>? folders) => [
    for (final folder in folders ?? const <RootFolder>[]) folder.path,
  ];

  T? _firstAvailable<T extends Object>(List<T> available, List<T?> preferred) =>
      preferred.nonNulls.where(available.contains).firstOrNull ??
      available.firstOrNull;

  Widget _buildRoute(BuildContext context) {
    final source = ref.watch(currentJellyfinInstanceProvider);
    final target = ref.watch(currentInstanceProvider(_type.target));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.jellyfinImportRoute(
                source?.label ?? '',
                target?.label ?? '',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const InstanceSelector(type: InstanceType.jellyfin),
          InstanceSelector(type: _type.target),
        ],
      ),
    );
  }

  Widget _buildOptions(
    BuildContext context,
    AsyncValue<List<QualityProfile>> qualityProfiles,
    AsyncValue<List<RootFolder>> rootFolders,
    int? qualityProfileId,
    String? rootFolderPath,
  ) {
    final l10n = context.l10n;
    if (qualityProfiles.hasError) {
      return ErrorDisplay(
        message: l10n.discoveryLoadProfilesFailed(
          describeError(qualityProfiles.error!, l10n),
        ),
        onRetry: _reloadOptions,
      );
    }
    if (rootFolders.hasError) {
      return ErrorDisplay(
        message: l10n.discoveryLoadFoldersFailed(
          describeError(rootFolders.error!, l10n),
        ),
        onRetry: _reloadOptions,
      );
    }
    final missingProfiles = qualityProfiles.valueOrNull?.isEmpty ?? false;
    final missingFolders = rootFolders.valueOrNull?.isEmpty ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ImportOptionsCard(
          serviceName: _serviceName,
          qualityProfiles: qualityProfiles.valueOrNull ?? const [],
          rootFolders: rootFolders.valueOrNull ?? const [],
          qualityProfileId: qualityProfileId,
          rootFolderPath: rootFolderPath,
          monitored: _monitored,
          onQualityProfileChanged: (id) =>
              setState(() => _qualityProfileId = id),
          onRootFolderChanged: (path) => setState(() => _rootFolderPath = path),
          onMonitoredChanged: (value) => setState(() => _monitored = value),
        ),
        if (rootFolderPath != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.folder_open),
              label: Text(l10n.jellyfinImportMapping),
              onPressed: () {
                final source = ref.read(currentJellyfinInstanceProvider);
                final target = ref.read(currentInstanceProvider(_type.target));
                if (source != null && target != null) {
                  final state = ref.read(jellyfinImportProvider(_type));
                  final items = state.candidates
                      .where(
                        (c) =>
                            state.selectedIds.isEmpty ||
                            state.selectedIds.contains(c.id),
                      )
                      .toList();
                  final service = ref.read(
                    jellyfinImportServiceProvider(source),
                  );
                  editJellyfinRootMapping(
                    context,
                    source,
                    target,
                    rootFolderPath,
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
                }
              },
            ),
          ),
        if (missingProfiles || missingFolders)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (missingProfiles)
                  Text(
                    l10n.jellyfinImportNoQualityProfiles(_serviceName),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (missingFolders)
                  Text(
                    l10n.jellyfinImportNoRootFolders(_serviceName),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                TextButton.icon(
                  onPressed: _reloadOptions,
                  icon: const Icon(Icons.refresh),
                  label: Text(l10n.commonRetry),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildScanStatus(BuildContext context, JellyfinImportState state) {
    final l10n = context.l10n;
    final error = state.scanError;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (state.isScanning) ...[
            Text(
              state.totalCount == 0
                  ? l10n.jellyfinImportLoadingCatalog(_serviceName)
                  : l10n.jellyfinImportScanProgress(
                      state.scannedCount,
                      state.totalCount,
                    ),
            ),
            LinearProgressIndicator(
              value: state.totalCount == 0
                  ? null
                  : state.scannedCount / state.totalCount,
            ),
          ],
          if (state.existingCount > 0)
            Text(
              l10n.jellyfinImportExistingCount(
                state.existingCount,
                _serviceName,
              ),
            ),
          if (error != null)
            ErrorDisplay(
              message: _describeScanError(context, error),
              onRetry: _notifier.scan,
            ),
        ],
      ),
    );
  }

  String _describeScanError(BuildContext context, Object error) {
    if (isJellyfinSessionExpired(error)) {
      return context.l10n.playbackSessionExpired;
    }
    return describeError(error, context.l10n);
  }

  Widget _buildSelectAll(BuildContext context, JellyfinImportState state) {
    return CheckboxListTile(
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(context.l10n.commonSelectAll),
      subtitle: Text(
        context.l10n.jellyfinImportCandidateCount(state.candidates.length),
      ),
      value: state.isAllSelected,
      onChanged: (value) => _notifier.selectAll(value ?? false),
    );
  }

  Widget _buildCandidate(
    JellyfinImportState state,
    JellyfinImportCandidate candidate,
  ) {
    return CheckboxListTile(
      key: ValueKey(candidate.id),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(importItemTitle(candidate.item)),
      subtitle: Text([...candidate.ids.map((id) => id.label)].join(' · ')),
      value: state.selectedIds.contains(candidate.id),
      onChanged: (_) => _notifier.toggle(candidate.id),
    );
  }

  Widget _buildEmpty(BuildContext context, JellyfinImportState state) {
    return EmptyState(
      icon: Icons.check_circle_outline,
      title: context.l10n.jellyfinImportEmptyTitle,
      subtitle: _describeEmpty(context, state),
    );
  }

  String _describeEmpty(BuildContext context, JellyfinImportState state) {
    final l10n = context.l10n;
    if (state.scannedCount > 0) {
      return l10n.jellyfinImportEmptySubtitle(_serviceName);
    }
    return switch (_type) {
      JellyfinImportType.movie => l10n.jellyfinImportEmptyLibraryMovies,
      JellyfinImportType.series => l10n.jellyfinImportEmptyLibrarySeries,
    };
  }

  Widget _buildExcludedHeader(BuildContext context, JellyfinImportState state) {
    return ListTile(
      leading: const Icon(Icons.block),
      title: Text(
        context.l10n.jellyfinImportExcludedCount(state.excluded.length),
      ),
      trailing: Icon(_showsExcluded ? Icons.expand_less : Icons.expand_more),
      onTap: () => setState(() => _showsExcluded = !_showsExcluded),
    );
  }

  Widget _buildExcluded(BuildContext context, JellyfinExcludedItem excluded) {
    return ListTile(
      title: Text(importItemTitle(excluded.item)),
      subtitle: Text(_describeReason(context, excluded.reason)),
    );
  }

  String _describeReason(BuildContext context, JellyfinExclusionReason reason) {
    final l10n = context.l10n;
    return switch (reason) {
      JellyfinExclusionReason.noExternalId =>
        l10n.jellyfinImportExcludedNoExternalId,
      JellyfinExclusionReason.noCompatibleId =>
        l10n.jellyfinImportExcludedNoCompatibleId(
          _serviceName,
          _type.providers.map((provider) => provider.label).join(', '),
        ),
      JellyfinExclusionReason.duplicate => l10n.jellyfinImportExcludedDuplicate,
    };
  }

  Widget _buildSubmitBar(
    BuildContext context,
    JellyfinImportState state,
    JellyfinImportOptions? options,
  ) {
    final count = state.selectedIds.length;
    final canSubmit = count > 0 && options != null && state.isScanComplete;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: canSubmit ? () => _notifier.start(options) : null,
            child: Text(
              count == 0
                  ? context.l10n.jellyfinImportSelectItems
                  : context.l10n.jellyfinImportSubmit(count),
            ),
          ),
        ),
      ),
    );
  }
}
