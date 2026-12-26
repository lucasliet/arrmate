import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart' show Level;

import '../core/services/logger_service.dart';
import '../domain/models/models.dart';
import '../presentation/providers/instances_provider.dart';
import '../presentation/providers/settings_provider.dart';
import '../presentation/router/app_router.dart';
import '../presentation/screens/activity/activity_tabs.dart';
import '../presentation/screens/activity/providers/activity_provider.dart';
import '../presentation/screens/activity/providers/qbittorrent_provider.dart';
import '../presentation/screens/activity/providers/watching_provider.dart';
import '../presentation/screens/calendar/providers/calendar_provider.dart';
import '../presentation/screens/movies/providers/movies_provider.dart';
import '../presentation/screens/series/providers/series_provider.dart';
import '../presentation/tour/app_tour_keys.dart';
import '../presentation/tour/tour_mockup_provider.dart';
import 'agent_constants.dart';
import 'agent_redaction.dart';
import 'agent_semantics_snapshot.dart';

/// Reads structured application state, readiness metadata, and read-only
/// semantics snapshots for the agent API (`GET /v1/health`, `GET /v1/state`).
class AgentStateReader {
  final ProviderContainer container;
  final GoRouter? Function() routerResolver;
  final SemanticsNode? Function()? rootSemanticsResolver;
  final bool Function() isFirstFrameRendered;
  final int Function() inFlightRequestsCount;
  final int Function() stateVersionReader;
  final List<AppLogEntry> Function() logsReader;

  AgentStateReader({
    required this.container,
    GoRouter? Function()? routerResolver,
    this.rootSemanticsResolver,
    required this.isFirstFrameRendered,
    required this.inFlightRequestsCount,
    required this.stateVersionReader,
    List<AppLogEntry> Function()? logsReader,
  }) : routerResolver = routerResolver ?? (() => maybeAppRouter),
       logsReader = logsReader ?? (() => logger.logs);

  /// Lightweight readiness payload for `GET /v1/health`.
  Map<String, dynamic> readHealth() {
    final router = routerResolver();
    final routerMounted =
        router != null &&
        (rootNavigatorKey.currentContext != null ||
            resolveTopRouteUri(router) != null);
    final firstFrame = isFirstFrameRendered();
    return {
      'ok': true,
      'ready': routerMounted && firstFrame,
      'routerMounted': routerMounted,
      'firstFrameRendered': firstFrame,
      'agentVersion': agentSentinel,
      'stateVersion': stateVersionReader(),
    };
  }

  /// Full structured state payload for `GET /v1/state`.
  Map<String, dynamic> readState() {
    final router = routerResolver();
    final topUri = router != null ? resolveTopRouteUri(router) : null;
    final routePath = topUri?.path;
    final tab = _resolveTab(routePath);
    final availableSubtabs = readAvailableActivitySubtabs();
    final subtab = routePath == '/activity'
        ? _resolveActiveActivitySubtab(availableSubtabs)
        : null;
    final tourActive = container.read(tourActiveProvider);
    final semantics = captureSemanticsSnapshot(
      routePath: routePath,
      rootNode: rootSemanticsResolver?.call(),
    );

    final providersSummary = _buildProvidersSummary(routePath);
    final providerLoading = _anyScreenProviderLoading(routePath);
    final inFlight = inFlightRequestsCount();

    return {
      'route': routePath ?? 'unknown',
      'tab': tab?.name,
      'subtab': subtab?.name,
      'availableSubtabs': [for (final s in availableSubtabs) s.name],
      'tourActive': tourActive,
      'modal': semantics.modal.toJson(),
      'snackbar': semantics.snackbar,
      'snackbarVisible': semantics.snackbarVisible,
      'selection': {
        'active': semantics.selectionActive,
        'count': semantics.selectedCount,
        'selectedLabels': semantics.selectedLabels,
      },
      'providers': providersSummary,
      'stateVersion': stateVersionReader(),
      'isLoading': inFlight > 0 || providerLoading,
      'inFlightRequests': inFlight,
      'recentErrors': _readRecentErrors(),
      'semantics': semantics.toJson(),
    };
  }

  /// Computes the list of Activity subtabs currently available using the exact
  /// same visibility rules as `ActivityScreen`.
  List<ActivitySubtab> readAvailableActivitySubtabs() {
    final hasQBittorrent =
        container.read(currentQBittorrentInstanceProvider) != null;
    final showsTorrents =
        hasQBittorrent ||
        container.read(tourMockupProvider(InstanceType.qbittorrent));
    final hasJellyfin = container.read(currentJellyfinInstanceProvider) != null;
    final watchingFeed = hasJellyfin
        ? (_peekAutoDispose(watchingItemsProvider)?.valueOrNull ??
              WatchingFeed.empty)
        : WatchingFeed.empty;
    final showsWatching = hasJellyfin && watchingFeed.isNotEmpty;
    return visibleActivitySubtabs(
      showsTorrents: showsTorrents,
      showsWatching: showsWatching,
    );
  }

  ActivitySubtab? _resolveActiveActivitySubtab(
    List<ActivitySubtab> availableSubtabs,
  ) {
    final tourKeys = container.read(appTourKeysProvider);
    final tabBarContext = tourKeys.activityTabBarKey.currentContext;
    if (tabBarContext == null) {
      return availableSubtabs.isNotEmpty ? availableSubtabs.first : null;
    }
    final controller = DefaultTabController.maybeOf(tabBarContext);
    if (controller == null) {
      return availableSubtabs.isNotEmpty ? availableSubtabs.first : null;
    }
    final index = controller.index;
    if (index >= 0 && index < availableSubtabs.length) {
      return availableSubtabs[index];
    }
    return null;
  }

  AppTab? _resolveTab(String? routePath) {
    if (routePath == null || routePath.isEmpty) return null;
    for (final tab in AppTab.values) {
      if (routePath == tab.path || routePath.startsWith('${tab.path}/')) {
        return tab;
      }
    }
    return null;
  }

  Map<String, dynamic> _buildProvidersSummary(String? routePath) {
    final instancesState = container.read(instancesProvider);
    final settings = container.read(settingsProvider);
    final countsByType = <String, int>{
      for (final type in InstanceType.values)
        type.name: instancesState.instances.where((i) => i.type == type).length,
    };

    final activeInstances = <String, Map<String, dynamic>?>{};
    for (final type in InstanceType.values) {
      final current = container.read(currentInstanceProvider(type));
      activeInstances[type.name] = current == null
          ? null
          : {
              'id': current.id,
              'label': current.label,
              'credentialsUnreadable': current.credentialsUnreadable,
            };
    }

    final summary = <String, dynamic>{
      'instances': {
        'isLoading': instancesState.isLoading,
        'total': instancesState.instances.length,
        'byType': countsByType,
        'active': activeInstances,
      },
      'settings': {'minimumSeedingDays': settings.minimumSeedingDays},
    };

    if (routePath == '/movies' ||
        (routePath?.startsWith('/movies/') ?? false)) {
      summary['movies'] = _asyncListSummary(container.read(moviesProvider));
    } else if (routePath == '/series' ||
        (routePath?.startsWith('/series/') ?? false)) {
      summary['series'] = _asyncListSummary(container.read(seriesProvider));
    } else if (routePath == '/calendar') {
      final cal = _peekAutoDispose(calendarProvider);
      if (cal != null) {
        summary['calendar'] = _asyncListSummary(cal);
      }
    } else if (routePath == '/activity') {
      final queue = _peekAutoDispose(queueProvider);
      if (queue != null) {
        summary['queue'] = _asyncListSummary(queue);
      }
      final torrents = _peekAutoDispose(qbittorrentTorrentsProvider);
      if (torrents != null) {
        summary['torrents'] = _asyncListSummary(torrents);
      }
      final watching = _peekAutoDispose(watchingItemsProvider);
      if (watching != null) {
        summary['watching'] = {
          'status': _asyncStatus(watching),
          'continueWatchingCount':
              watching.valueOrNull?.continueWatching.length ?? 0,
          'nextUpCount': watching.valueOrNull?.nextUp.length ?? 0,
        };
      }
    }

    return summary;
  }

  bool _anyScreenProviderLoading(String? routePath) {
    if (container.read(instancesProvider).isLoading) return true;
    if (routePath == '/movies') {
      return container.read(moviesProvider).isLoading;
    }
    if (routePath == '/series') {
      return container.read(seriesProvider).isLoading;
    }
    if (routePath == '/calendar') {
      return _peekAutoDispose(calendarProvider)?.isLoading ?? false;
    }
    if (routePath == '/activity') {
      final queueLoading = _peekAutoDispose(queueProvider)?.isLoading ?? false;
      final torrentsLoading =
          _peekAutoDispose(qbittorrentTorrentsProvider)?.isLoading ?? false;
      final watchingLoading =
          _peekAutoDispose(watchingItemsProvider)?.isLoading ?? false;
      return queueLoading || torrentsLoading || watchingLoading;
    }
    return false;
  }

  /// Reads an `autoDispose` provider ONLY if it is already active in the
  /// container, avoiding triggering fresh network calls on passive `/v1/state`
  /// reads.
  AsyncValue<T>? _peekAutoDispose<T>(
    AutoDisposeAsyncNotifierProvider<dynamic, T> provider,
  ) {
    if (!container.exists(provider)) return null;
    return container.read(provider);
  }

  Map<String, dynamic> _asyncListSummary<T>(AsyncValue<List<T>> value) {
    return {
      'status': _asyncStatus(value),
      'count': value.valueOrNull?.length ?? 0,
      'hasError': value.hasError,
    };
  }

  String _asyncStatus<T>(AsyncValue<T> value) {
    if (value.isLoading) return 'loading';
    if (value.hasError) return 'error';
    return 'data';
  }

  List<Map<String, dynamic>> _readRecentErrors({int limit = 20}) {
    final entries = logsReader()
        .where(
          (entry) =>
              entry.level == Level.error ||
              entry.level == Level.warning ||
              entry.level == Level.fatal,
        )
        .take(limit);
    return [
      for (final entry in entries)
        {
          'time': entry.time.toUtc().toIso8601String(),
          'level': entry.level.name,
          'message': redactErrorMessage(entry.message),
          if (entry.error != null) 'error': redactErrorMessage(entry.error!),
        },
    ];
  }
}
