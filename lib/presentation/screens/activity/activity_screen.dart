import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/models.dart';
import '../../adaptive/content_layout.dart';
import '../../providers/instances_provider.dart';
import '../../tour/app_tour_keys.dart';
import '../../tour/tour_mock_data.dart';
import '../../tour/tour_mockup_provider.dart';
import '../../tour/widgets/tour_mockup_banner.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/instance_load_failure_banner.dart';
import '../../widgets/notification_icon_button.dart';
import 'activity_tabs.dart';
import 'history_screen.dart';
import 'providers/activity_provider.dart';
import 'providers/history_provider.dart';
import 'providers/qbittorrent_provider.dart';
import 'providers/torrent_link_provider.dart';
import 'providers/watching_provider.dart';
import 'qbittorrent_tab.dart';
import 'watching_route_refresh.dart';
import 'watching_tab.dart';
import 'widgets/queue_list_item.dart';
import 'widgets/queue_options_sheet.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../l10n/labels.dart';

/// Main screen showing current download queue and history.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qbittorrentInstance = ref.watch(currentQBittorrentInstanceProvider);
    final hasQBittorrent = qbittorrentInstance != null;
    final jellyfinInstance = ref.watch(currentJellyfinInstanceProvider);
    final hasJellyfin = jellyfinInstance != null;
    final watchingFeed = hasJellyfin
        ? (ref.watch(watchingItemsProvider).valueOrNull ?? WatchingFeed.empty)
        : WatchingFeed.empty;
    final showsWatching = hasJellyfin && watchingFeed.isNotEmpty;
    final tourKeys = ref.watch(appTourKeysProvider);
    // The tour explains torrents, so the tab is also shown while it runs
    // without a qBittorrent instance, backed by sample torrents.
    final showsTorrents =
        hasQBittorrent ||
        ref.watch(tourMockupProvider(InstanceType.qbittorrent));
    final visibleSubtabs = visibleActivitySubtabs(
      showsTorrents: showsTorrents,
      showsWatching: showsWatching,
    );
    final tabCount = visibleSubtabs.length;
    final tabs = TabBarView(
      children: [
        for (final subtab in visibleSubtabs)
          switch (subtab) {
            ActivitySubtab.queue => const _QueueTab(),
            ActivitySubtab.history => const HistoryScreen(),
            ActivitySubtab.torrents => const QBittorrentTab(),
            ActivitySubtab.watching => const WatchingTab(),
          },
      ],
    );

    return WatchingRouteRefresh(
      child: AdaptiveLayout(
        builder: (context) {
          final isWide = ContentLayout.of(context).hasWideSections;
          return DefaultTabController(
            length: tabCount,
            child: Scaffold(
              appBar: AppBar(
                title: Text(context.l10n.labelTabActivity),
                toolbarHeight: isWide ? 88 : null,
                titleSpacing: isWide ? 32 : null,
                bottom: TabBar(
                  key: tourKeys.activityTabBarKey,
                  isScrollable: isWide,
                  tabAlignment: isWide ? TabAlignment.start : null,
                  labelPadding: isWide
                      ? const EdgeInsets.symmetric(horizontal: 32)
                      : null,
                  tabs: [
                    for (final subtab in visibleSubtabs)
                      switch (subtab) {
                        ActivitySubtab.queue => Tab(
                          text: context.l10n.activityTabQueue,
                        ),
                        ActivitySubtab.history => Tab(
                          text: context.l10n.activityTabHistory,
                        ),
                        ActivitySubtab.torrents => Tab(
                          key: tourKeys.activityTorrentsTabKey,
                          text: context.l10n.activityTabTorrents,
                        ),
                        ActivitySubtab.watching => Tab(
                          text: context.l10n.activityTabWatching,
                        ),
                      },
                  ],
                ),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: () {
                      ref.invalidate(queueProvider);
                      ref.invalidate(activityHistoryProvider);
                      if (hasQBittorrent) {
                        ref.invalidate(qbittorrentTorrentsProvider);
                        ref.invalidate(torrentLinkIndexProvider);
                      }
                      if (hasJellyfin) {
                        ref.invalidate(watchingItemsProvider);
                      }
                    },
                  ),
                  const NotificationIconButton(),
                ],
              ),
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: ContentLayout.maximumActivityWidth,
                  ),
                  child: tabs,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _QueueTab extends ConsumerStatefulWidget {
  const _QueueTab();

  @override
  ConsumerState<_QueueTab> createState() => _QueueTabState();
}

class _QueueTabState extends ConsumerState<_QueueTab> {
  QueueQuery _query = const QueueQuery();

  @override
  Widget build(BuildContext context) {
    final queueState = ref.watch(queueProvider);
    final failures = ref
        .watch(queueFailuresProvider)
        .map((failure) => failure.withMessage(context.l10n.queueLoadFailed))
        .toList();
    final tourKeys = ref.watch(appTourKeysProvider);
    final showsTourMockup = ref.watch(tourMediaMockupProvider);

    return Column(
      children: [
        if (failures.isNotEmpty)
          InstanceLoadFailureBanner(
            failures: failures,
            onRetry: () => ref.read(queueProvider.notifier).refresh(),
          ),
        Expanded(
          child: queueState.when(
            data: (items) {
              if (items.isEmpty) {
                if (showsTourMockup) return _buildTourMockup(tourKeys);

                return RefreshIndicator(
                  onRefresh: () async => ref.refresh(queueProvider),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: SizedBox(
                      height: MediaQuery.of(context).size.height - 200,
                      child: EmptyState(
                        icon: Icons.check_circle_outline,
                        title: context.l10n.queueEmptyTitle,
                        subtitle: context.l10n.queueEmptySubtitle,
                      ),
                    ),
                  ),
                );
              }

              final view = buildQueueView(items, _query);

              return RefreshIndicator(
                onRefresh: () async => ref.refresh(queueProvider),
                child: ListView.builder(
                  padding: const EdgeInsets.only(top: 16, bottom: 16),
                  itemCount: view.items.isEmpty ? 2 : view.items.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _buildSummary(context, items, view);
                    }
                    if (view.items.isEmpty) {
                      return SizedBox(
                        height: MediaQuery.sizeOf(context).height - 300,
                        child: EmptyState(
                          icon: Icons.filter_alt_off_outlined,
                          title: context.l10n.queueNoMatchTitle,
                          subtitle: context.l10n.queueNoMatchSubtitle,
                          action: TextButton(
                            onPressed: () => setState(() {
                              _query = QueueQuery(
                                sortField: _query.sortField,
                                ascending: _query.ascending,
                              );
                            }),
                            child: Text(context.l10n.commonClearFilters),
                          ),
                        ),
                      );
                    }
                    return QueueListItem(
                      key: index == 1 ? tourKeys.activityQueueKey : null,
                      item: view.items[index - 1],
                    );
                  },
                ),
              );
            },
            error: (error, stack) => ErrorDisplay(
              message: describeError(error, context.l10n),
              onRetry: () => ref.refresh(queueProvider),
            ),
            loading: () => LoadingIndicator(message: context.l10n.queueLoading),
          ),
        ),
      ],
    );
  }

  /// Builds the sample queue shown while the guided tour runs without a
  /// Radarr or Sonarr instance, so the download steps have visible cards.
  ///
  /// The cards are inert and never persisted: they vanish as soon as the tour
  /// is finished or skipped, restoring the real empty state.
  Widget _buildTourMockup(AppTourKeys tourKeys) {
    final items = TourMockData.queueItems();

    return ListView(
      padding: const EdgeInsets.only(top: 16, bottom: 16),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: TourMockupBanner(),
        ),
        for (var index = 0; index < items.length; index++)
          TourMockup(
            child: QueueListItem(
              key: index == 0 ? tourKeys.activityQueueKey : null,
              item: items[index],
            ),
          ),
      ],
    );
  }

  Widget _buildSummary(
    BuildContext context,
    List<QueueItem> source,
    QueueViewResult view,
  ) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 12),
      child: Row(
        children: [
          Text(
            l10n.queueTaskCount(view.items.length),
            style: theme.textTheme.titleSmall,
          ),
          if (view.problemCount > 0) ...[
            const SizedBox(width: 6),
            Text(
              l10n.queueProblemCount(view.problemCount),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const Spacer(),
          IconButton(
            tooltip: l10n.queueOptions,
            onPressed: () => _showOptions(context, source),
            icon: Badge(
              isLabelVisible: _query.hasFilters,
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
    );
  }

  void _showOptions(BuildContext context, List<QueueItem> items) {
    final instances = ref.read(instancesProvider).instances;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return QueueOptionsSheet(
          items: items,
          instances: instances,
          query: _query,
          onApply: (query) {
            if (!mounted) return;
            setState(() => _query = query);
          },
        );
      },
    );
  }
}
