import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../domain/models/models.dart';
import '../../adaptive/content_layout.dart';
import '../../providers/instances_provider.dart';
import '../../providers/settings_provider.dart';
import '../../shared/widgets/batch_action_bar.dart';
import '../../shared/widgets/batch_actions_handler.dart';
import '../../shared/widgets/media_add_menu.dart';
import '../../tour/app_tour_keys.dart';
import '../../tour/tour_mock_data.dart';
import '../../tour/tour_mockup_provider.dart';
import '../../tour/widgets/tour_mockup_banner.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/instance_selector.dart';
import '../../widgets/notification_icon_button.dart';
import '../../widgets/sort_bottom_sheet.dart';
import 'providers/series_provider.dart';
import 'widgets/series_card.dart';
import 'widgets/series_list_tile.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../l10n/labels.dart';

/// The main screen displaying the list of series in the library, with sorting and filtering.
class SeriesScreen extends ConsumerStatefulWidget {
  const SeriesScreen({super.key});

  @override
  ConsumerState<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends ConsumerState<SeriesScreen> {
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _selectedIds = {};

  bool get _isSelecting => _selectedIds.isNotEmpty;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSelection(int id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _clearSelection() => setState(() => _selectedIds.clear());

  void _selectAll(List<Series> seriesList) {
    setState(() {
      _selectedIds
        ..clear()
        ..addAll(seriesList.map((s) => s.id));
    });
  }

  List<Series> _resolveSelected(List<Series> seriesList) {
    return seriesList.where((s) => _selectedIds.contains(s.id)).toList();
  }

  void _showSortSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        final currentSort = ref.read(seriesSortProvider);
        final rootFolders =
            (ref.read(seriesProvider).valueOrNull ?? const <Series>[])
                .map((series) => series.rootFolderPath)
                .whereType<String>()
                .toSet()
                .toList()
              ..sort();
        return SortBottomSheet<SeriesSortOption, SeriesFilter>(
          title: context.l10n.seriesSortAndFilter,
          currentSort: currentSort.option,
          isAscending: currentSort.isAscending,
          currentFilter: currentSort.filter,
          sortOptions: SeriesSortOption.values,
          filterOptions: SeriesFilter.values,
          sortLabelBuilder: (option) => option.localizedLabel(context.l10n),
          filterLabelBuilder: (filter) => filter.localizedLabel(context.l10n),
          onSortChanged: (option) {
            ref
                .read(seriesSortProvider.notifier)
                .update(currentSort.copyWith(option: option));
          },
          onAscendingChanged: (ascending) {
            ref
                .read(seriesSortProvider.notifier)
                .update(currentSort.copyWith(isAscending: ascending));
          },
          onFilterChanged: (filter) {
            ref
                .read(seriesSortProvider.notifier)
                .update(currentSort.copyWith(filter: filter));
          },
          additionalFilters: rootFolders.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.seriesRootFolderHeader,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilterChip(
                            label: Text(context.l10n.seriesAllFolders),
                            selected: currentSort.rootFolderPath == null,
                            onSelected: (selected) {
                              if (!selected) return;
                              ref
                                  .read(seriesSortProvider.notifier)
                                  .update(
                                    currentSort.copyWith(
                                      clearRootFolderPath: true,
                                    ),
                                  );
                              Navigator.pop(context);
                            },
                          ),
                          for (final path in rootFolders)
                            FilterChip(
                              label: Text(path),
                              selected: currentSort.rootFolderPath == path,
                              onSelected: (selected) {
                                if (!selected) return;
                                ref
                                    .read(seriesSortProvider.notifier)
                                    .update(
                                      currentSort.copyWith(
                                        rootFolderPath: path,
                                      ),
                                    );
                                Navigator.pop(context);
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  /// Runs a batch [action], then reports the outcome and leaves selection
  /// mode. The selection is kept when the user cancels.
  Future<void> _runBatchAction(
    BuildContext context,
    Future<BatchActionResult?> Function(BatchActionsHandler handler) action,
  ) async {
    final handler = BatchActionsHandler(
      ref,
      itemTitles: {
        for (final series in ref.read(seriesProvider).valueOrNull ?? [])
          series.id: series.title,
      },
    );
    final result = await action(handler);
    if (!mounted || !context.mounted) return;
    if (result == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
    if (result.unattemptedIds case final remaining?) {
      setState(() => _selectedIds.retainAll(remaining));
    } else {
      _clearSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      currentSonarrInstanceProvider.select((instance) => instance?.id),
      (previous, next) {
        if (previous == null || previous == next) return;
        _searchController.clear();
        if (_selectedIds.isEmpty) return;
        setState(_selectedIds.clear);
      },
    );
    final seriesAsync = ref.watch(filteredSeriesProvider);
    final settings = ref.watch(settingsProvider);
    final tourKeys = ref.watch(appTourKeysProvider);
    final showsTourMockup = ref.watch(tourMockupProvider(InstanceType.sonarr));

    return AdaptiveLayout(
      builder: (context) {
        final isWide = ContentLayout.of(context).hasWideToolbar;
        return Scaffold(
          body: RefreshIndicator(
            onRefresh: () async {
              ref.read(seriesSearchProvider.notifier).update('');
              _searchController.clear();
              await ref.read(seriesProvider.notifier).refresh();
            },
            child: CustomScrollView(
              // A filtered library can be shorter than the viewport. Without
              // this, the list cannot overscroll and pull-to-refresh never
              // starts.
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                _isSelecting
                    ? _buildSelectionAppBar(context, seriesAsync)
                    : _isSearching
                    ? _buildSearchAppBar(context)
                    : _buildNormalAppBar(context, settings),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: isWide ? 32 : 16),
                  sliver: seriesAsync.when(
                    data: (seriesList) {
                      if (seriesList.isEmpty) {
                        final isFiltered =
                            ref.read(seriesSearchProvider).isNotEmpty ||
                            ref.read(seriesSortProvider).filter !=
                                SeriesFilter.all;

                        if (showsTourMockup && !isFiltered) {
                          return _buildTourMockup(settings, tourKeys, isWide);
                        }

                        return SliverFillRemaining(
                          child: EmptyState(
                            icon: isFiltered
                                ? Icons.filter_list_off
                                : Icons.tv_outlined,
                            title: isFiltered
                                ? context.l10n.seriesNoResultsFound
                                : context.l10n.seriesNoSeriesFound,
                            subtitle: isFiltered
                                ? context.l10n.seriesNoResultsSubtitle
                                : context.l10n.seriesEmptySubtitle,
                          ),
                        );
                      }

                      if (settings.viewMode == ViewMode.list) {
                        return SliverList(
                          delegate: SliverChildBuilderDelegate((
                            context,
                            index,
                          ) {
                            final series = seriesList[index];
                            return SeriesListTile(
                              key: index == 0
                                  ? tourKeys.seriesLibraryKey
                                  : null,
                              series: series,
                              isSelected: _selectedIds.contains(series.id),
                              onTap: _isSelecting
                                  ? () => _toggleSelection(series.id)
                                  : () => context.go('/series/${series.id}'),
                              onLongPress: () => _toggleSelection(series.id),
                            );
                          }, childCount: seriesList.length),
                        );
                      }

                      return SliverGrid(
                        gridDelegate: isWide
                            ? _wideGridDelegate
                            : _libraryGridDelegate,
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final series = seriesList[index];
                          return SeriesCard(
                            key: index == 0 ? tourKeys.seriesLibraryKey : null,
                            series: series,
                            isSelected: _selectedIds.contains(series.id),
                            onTap: _isSelecting
                                ? () => _toggleSelection(series.id)
                                : () => context.go('/series/${series.id}'),
                            onLongPress: () => _toggleSelection(series.id),
                          );
                        }, childCount: seriesList.length),
                      );
                    },
                    error: (error, stack) => SliverFillRemaining(
                      child: ErrorDisplay(
                        message: describeError(error, context.l10n),
                        onRetry: () =>
                            ref.read(seriesProvider.notifier).refresh(),
                      ),
                    ),
                    loading: () => SliverFillRemaining(
                      child: LoadingIndicator(
                        message: context.l10n.seriesLoadingSeries,
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  // Leaves the last row clear of the floating add button.
                  padding: EdgeInsets.only(
                    bottom: _isSelecting || isWide ? 16 : 88,
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: _isSelecting
              ? BatchActionBar(
                  selectedCount: _selectedIds.length,
                  actions: [
                    BatchAction(
                      icon: Icons.bookmark,
                      label: context.l10n.commonMonitor,
                      onPressed: () => _runBatchAction(
                        context,
                        (h) => h.setSeriesMonitored(
                          context,
                          _resolveSelected(
                            seriesAsync.valueOrNull ?? const <Series>[],
                          ),
                          monitored: true,
                        ),
                      ),
                    ),
                    BatchAction(
                      icon: Icons.bookmark_border,
                      label: context.l10n.commonUnmonitor,
                      onPressed: () => _runBatchAction(
                        context,
                        (h) => h.setSeriesMonitored(
                          context,
                          _resolveSelected(
                            seriesAsync.valueOrNull ?? const <Series>[],
                          ),
                          monitored: false,
                        ),
                      ),
                    ),
                    BatchAction(
                      icon: Icons.delete_outline,
                      label: context.l10n.commonDelete,
                      isDestructive: true,
                      submenu: [
                        BatchAction(
                          icon: Icons.delete_outline,
                          label: context.l10n.commonDelete,
                          isDestructive: true,
                          onPressed: () => _runBatchAction(
                            context,
                            (h) => h.deleteSeriesList(
                              context,
                              _selectedIds.toList(),
                              deleteFiles: false,
                            ),
                          ),
                        ),
                        BatchAction(
                          icon: Icons.delete_sweep,
                          label: context.l10n.commonDeleteFiles,
                          isDestructive: true,
                          onPressed: () => _runBatchAction(
                            context,
                            (h) => h.deleteSeriesFiles(
                              context,
                              _selectedIds.toList(),
                            ),
                          ),
                        ),
                        BatchAction(
                          icon: Icons.delete_forever,
                          label: context.l10n.commonPurge,
                          isDestructive: true,
                          onPressed: () => _runBatchAction(
                            context,
                            (h) => h.purgeSeriesList(
                              context,
                              _selectedIds.toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              : null,
          floatingActionButton: _isSelecting || isWide
              ? null
              : FloatingActionButton(
                  onPressed: () => showMediaAddMenu(
                    context,
                    type: JellyfinImportType.series,
                    hasJellyfin:
                        ref.read(currentJellyfinInstanceProvider) != null,
                  ),
                  child: const Icon(Icons.add),
                ),
        );
      },
    );
  }

  /// Grid layout shared by the real library and the guided tour mockup.
  static const SliverGridDelegateWithMaxCrossAxisExtent _libraryGridDelegate =
      SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 120,
        childAspectRatio: 2 / 3,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      );

  static const SliverGridDelegateWithMaxCrossAxisExtent _wideGridDelegate =
      SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 208,
        childAspectRatio: 2 / 3,
        crossAxisSpacing: 20,
        mainAxisSpacing: 20,
      );

  /// Builds the sample library shown while the guided tour runs without a
  /// Sonarr instance, so every series step has a visible card to highlight.
  ///
  /// The cards are inert and never persisted: they vanish as soon as the tour
  /// is finished or skipped, restoring the real empty state.
  Widget _buildTourMockup(
    SettingsState settings,
    AppTourKeys tourKeys,
    bool isWide,
  ) {
    final seriesList = TourMockData.series();

    return SliverMainAxisGroup(
      slivers: [
        const SliverToBoxAdapter(child: TourMockupBanner()),
        if (settings.viewMode == ViewMode.list)
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              return TourMockup(
                child: SeriesListTile(
                  key: index == 0 ? tourKeys.seriesLibraryKey : null,
                  series: seriesList[index],
                ),
              );
            }, childCount: seriesList.length),
          )
        else
          SliverGrid(
            gridDelegate: isWide ? _wideGridDelegate : _libraryGridDelegate,
            delegate: SliverChildBuilderDelegate((context, index) {
              return TourMockup(
                child: SeriesCard(
                  key: index == 0 ? tourKeys.seriesLibraryKey : null,
                  series: seriesList[index],
                ),
              );
            }, childCount: seriesList.length),
          ),
      ],
    );
  }

  Widget _buildNormalAppBar(BuildContext context, SettingsState settings) {
    final isWide = ContentLayout.of(context).hasWideToolbar;
    final actions = <Widget>[
      const InstanceSelector(type: InstanceType.sonarr),
      IconButton(
        icon: const Icon(Icons.search),
        onPressed: () => setState(() => _isSearching = true),
      ),
      IconButton(
        icon: const Icon(Icons.sort),
        onPressed: () => _showSortSheet(context, ref),
      ),
      IconButton(
        icon: Icon(
          settings.viewMode == ViewMode.grid
              ? Icons.view_list
              : Icons.grid_view,
        ),
        tooltip: settings.viewMode == ViewMode.grid
            ? context.l10n.seriesSwitchToList
            : context.l10n.seriesSwitchToGrid,
        onPressed: () {
          final newMode = settings.viewMode == ViewMode.grid
              ? ViewMode.list
              : ViewMode.grid;
          ref.read(settingsProvider.notifier).setViewMode(newMode);
        },
      ),
      const NotificationIconButton(),
      if (isWide) ...[
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: () => showMediaAddMenu(
            context,
            type: JellyfinImportType.series,
            hasJellyfin: ref.read(currentJellyfinInstanceProvider) != null,
          ),
          icon: const Icon(Icons.add),
          label: Text(context.l10n.seriesAddSeries),
        ),
        const SizedBox(width: 24),
      ],
    ];
    if (isWide) {
      return SliverAppBar(
        toolbarHeight: 88,
        titleSpacing: 32,
        title: Text(context.l10n.commonSeries),
        actions: actions,
      );
    }
    return SliverAppBar.medium(
      pinned: false,
      floating: false,
      title: Text(context.l10n.commonSeries),
      actions: actions,
    );
  }

  Widget _buildSearchAppBar(BuildContext context) {
    return SliverAppBar(
      pinned: true,
      floating: true,
      toolbarHeight: 64,
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: TextField(
          controller: _searchController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: context.l10n.seriesSearchHint,
            border: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
          onChanged: (value) =>
              ref.read(seriesSearchProvider.notifier).update(value),
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.close),
          onPressed: () {
            setState(() {
              _isSearching = false;
              _searchController.clear();
            });
            ref.read(seriesSearchProvider.notifier).update('');
          },
        ),
      ],
    );
  }

  Widget _buildSelectionAppBar(
    BuildContext context,
    AsyncValue<List<Series>> seriesAsync,
  ) {
    final allSeries = seriesAsync.valueOrNull ?? const <Series>[];
    return SliverAppBar(
      pinned: true,
      title: Text(context.l10n.seriesSelectedCount(_selectedIds.length)),
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: _clearSelection,
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.select_all),
          tooltip: context.l10n.commonSelectAll,
          onPressed: () => _selectAll(allSeries),
        ),
      ],
    );
  }
}
