import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants/api_constants.dart';
import '../core/network/api_error.dart';
import '../core/security/vault_key_store.dart';
import '../core/services/purge_service.dart';
import '../core/utils/torrent_deletion_rules.dart';
import '../core/utils/torrent_pause_settle.dart';
import '../data/api/qbittorrent_service.dart';
import '../domain/models/models.dart';
import '../presentation/providers/data_providers.dart';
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
import '../presentation/widgets/instance_load_failure_banner.dart';
import 'agent_action_validation.dart';
import 'agent_confirm_store.dart';
import 'agent_constants.dart';
import 'agent_dtos.dart';
import 'agent_error.dart';
import 'agent_provider_cache.dart';
import 'agent_qbittorrent_auth_lock.dart';
import 'agent_redaction.dart';
import 'agent_semantics_snapshot.dart';
import 'agent_state_reader.dart';

/// Allowed route patterns for `navigate.route` (no `extra` payload, player
/// excluded).
final List<RegExp> _allowedNavigateRoutePatterns = [
  RegExp(r'^/movies(?:/\d+)?$'),
  RegExp(r'^/series(?:/\d+(?:/season/\d+(?:/episode/\d+)?)?)?$'),
  RegExp(r'^/calendar$'),
  RegExp(r'^/activity$'),
  RegExp(r'^/discover$'),
  RegExp(r'^/search$'),
  RegExp(r'^/notifications$'),
  RegExp(
    r'^/settings(?:/(?:assistant|system-management|backup|logs|health|'
    r'system-overview|version-history|diagnostics|quality-profiles|'
    r'notifications|instance/[A-Za-z0-9_-]+))?$',
  ),
];

/// Executes Phase 1 and Phase 2 typed agent actions against the live
/// [ProviderContainer] and [GoRouter].
class AgentActionExecutor {
  final ProviderContainer container;
  final AgentStateReader stateReader;
  final AgentProviderCache providerCache;
  final AgentQBittorrentAuthLock qbitAuthLock;
  final AgentConfirmStore confirmStore;
  final GoRouter? Function() routerResolver;
  final Future<void> Function()? _frameWaiter;
  final Future<void> Function(Duration duration) settleDelay;
  final Duration frameTimeout;
  final void Function() onStateMutated;

  AgentActionExecutor({
    required this.container,
    required this.stateReader,
    required this.providerCache,
    required this.qbitAuthLock,
    required this.confirmStore,
    GoRouter? Function()? routerResolver,
    Future<void> Function()? frameWaiter,
    Future<void> Function(Duration duration)? settleDelay,
    this.frameTimeout = agentFrameTimeout,
    required this.onStateMutated,
  }) : routerResolver = routerResolver ?? (() => maybeAppRouter),
       _frameWaiter = frameWaiter,
       settleDelay = settleDelay ?? Future<void>.delayed;

  /// Dispatches [actionName] with [params] and returns its result payload.
  ///
  /// Validates [params] against the published catalog schema and translates
  /// every [ApiError] raised by upstream services into a typed [AgentError].
  Future<Map<String, dynamic>> execute(
    String actionName,
    Map<String, dynamic> params,
  ) async {
    final definition = findAgentActionDefinition(actionName);
    if (definition == null) {
      throw AgentError.notFound(
        isCatalogActionName(actionName)
            ? 'Unknown action.'
            : 'Unknown action "${redactErrorMessage(actionName)}".',
        details: {
          'action': isCatalogActionName(actionName)
              ? actionName
              : redactErrorMessage(actionName),
        },
      );
    }
    validateAgentActionParams(actionName, params, definition: definition);

    try {
      return await _dispatch(actionName, params);
    } on AgentError {
      rethrow;
    } on UnauthorizedError catch (error) {
      throw AgentError.upstreamUnauthorized(error.message);
    } on TimeoutError catch (error) {
      throw AgentError.timeout(error.message);
    } on ConnectionError catch (error) {
      throw AgentError(
        statusCode: 502,
        code: AgentErrorCode.actionFailed,
        message: redactErrorMessage(error),
        retryable: true,
      );
    } on ApiError catch (error) {
      throw AgentError(
        statusCode: 502,
        code: AgentErrorCode.actionFailed,
        message: redactErrorMessage(error),
      );
    }
  }

  Future<Map<String, dynamic>> _dispatch(
    String actionName,
    Map<String, dynamic> params,
  ) async {
    switch (actionName) {
      case 'navigate.tab':
        return _navigateTab(params);
      case 'navigate.back':
        return _navigateBack(params);
      case 'navigate.route':
        return _navigateRoute(params);
      case 'activity.subtab':
        return _activitySubtab(params);
      case 'movies.list':
        return _moviesList(params);
      case 'series.list':
        return _seriesList(params);
      case 'calendar.list':
        return _calendarList(params);
      case 'queue.list':
        return _queueList(params);
      case 'watching.list':
        return _watchingList(params);
      case 'torrents.list':
        return _torrentsList(params);
      case 'torrents.retryAuth':
        return _torrentsRetryAuth();
      case 'history.list':
        return _historyList(params);
      case 'instances.add':
        return _instancesAdd(params);
      case 'torrents.pause':
        return _torrentsSetPaused(params, paused: true);
      case 'torrents.resume':
        return _torrentsSetPaused(params, paused: false);
      case 'torrents.delete':
        return _torrentsDelete(params);
      case 'torrents.remove':
        return _torrentsRemove(params);
      case 'queue.remove':
        return _queueRemove(params);
      default:
        throw AgentError.notFound(
          isCatalogActionName(actionName)
              ? 'Unknown action.'
              : 'Unknown action "${redactErrorMessage(actionName)}".',
          details: {
            'action': isCatalogActionName(actionName)
                ? actionName
                : redactErrorMessage(actionName),
          },
        );
    }
  }

  /// Waits for `SchedulerBinding.endOfFrame` up to [frameTimeout].
  Future<void> waitForFrame() async {
    if (_frameWaiter != null) {
      await _frameWaiter();
      return;
    }
    try {
      final binding = SchedulerBinding.instance;
      binding.scheduleFrame();
      await binding.endOfFrame.timeout(frameTimeout);
    } on TimeoutException {
      // Frame timeout is non-fatal when no frame is scheduled in headless unit
      // tests; callers still receive the latest provider state.
    } catch (_) {
      // Ignore when binding is unavailable in pure Dart tests.
    }
  }

  /// Optionally waits briefly until `state['isLoading'] == false`, bounded by
  /// [frameTimeout].
  Future<void> waitForIdleIfRequested(Map<String, dynamic> params) async {
    if (params['waitForIdle'] != true) return;
    final deadline = DateTime.now().add(frameTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await waitForFrame();
      final state = stateReader.readState();
      if (state['isLoading'] != true) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  // ---- Navigation ---------------------------------------------------------

  Future<Map<String, dynamic>> _navigateTab(Map<String, dynamic> params) async {
    final tabName = _requireString(params, 'tab');
    final tab = AppTab.values.where((t) => t.name == tabName).firstOrNull;
    if (tab == null) {
      throw AgentError.invalidParams(
        'Invalid tab "$tabName".',
        details: {
          'allowed': [for (final t in AppTab.values) t.name],
        },
      );
    }
    final router = _requireRouter();
    router.go(tab.path);
    onStateMutated();
    await waitForFrame();
    return {'tab': tab.name, 'route': tab.path};
  }

  Future<Map<String, dynamic>> _navigateBack(
    Map<String, dynamic> params,
  ) async {
    final router = _requireRouter();
    final popped = router.canPop();
    if (popped) {
      router.pop();
      onStateMutated();
      await waitForFrame();
    }
    final top = resolveTopRouteUri(router)?.path;
    return {'popped': popped, 'route': top ?? 'unknown'};
  }

  Future<Map<String, dynamic>> _navigateRoute(
    Map<String, dynamic> params,
  ) async {
    final rawRoute = _requireString(params, 'route').trim();
    final push = _optionalBool(params, 'push') ?? false;
    final uri = Uri.tryParse(rawRoute);
    if (uri == null || uri.hasScheme || !uri.path.startsWith('/')) {
      throw AgentError.invalidParams(
        'Route must be an internal path starting with "/".',
      );
    }
    if (uri.path == '/player' || uri.path.startsWith('/player/')) {
      throw const AgentError(
        statusCode: 400,
        code: AgentErrorCode.forbiddenRoute,
        message: 'Route "/player" requires an extra payload and is excluded.',
      );
    }
    final allowed = _allowedNavigateRoutePatterns.any(
      (pattern) => pattern.hasMatch(uri.path),
    );
    if (!allowed) {
      throw AgentError(
        statusCode: 400,
        code: AgentErrorCode.forbiddenRoute,
        message: 'Route "${uri.path}" is not supported by navigate.route.',
      );
    }
    final router = _requireRouter();
    if (push) {
      unawaited(router.push(rawRoute));
    } else {
      router.go(rawRoute);
    }
    onStateMutated();
    await waitForFrame();
    return {'route': resolveTopRouteUri(router)?.path ?? uri.path};
  }

  Future<Map<String, dynamic>> _activitySubtab(
    Map<String, dynamic> params,
  ) async {
    final rawSubtab = _requireString(params, 'subtab');
    final subtab = ActivitySubtab.tryParse(rawSubtab);
    if (subtab == null) {
      throw AgentError.invalidParams(
        'Invalid activity subtab "$rawSubtab".',
        details: {
          'allowed': [for (final s in ActivitySubtab.values) s.name],
        },
      );
    }

    final router = _requireRouter();
    final currentPath = resolveTopRouteUri(router)?.path;
    if (currentPath != '/activity') {
      router.go('/activity');
      onStateMutated();
      await waitForFrame();
    }

    final hasJellyfin = container.read(currentJellyfinInstanceProvider) != null;
    if (subtab == ActivitySubtab.watching && hasJellyfin) {
      try {
        await providerCache.keepAliveAndReadFuture(
          watchingItemsProvider,
          watchingItemsProvider.future,
        );
        await waitForFrame();
      } catch (_) {
        // Fall through to visibility check below.
      }
    }

    final available = stateReader.readAvailableActivitySubtabs();
    final showsTorrents = available.contains(ActivitySubtab.torrents);
    final showsWatching = available.contains(ActivitySubtab.watching);
    final targetIndex = activitySubtabIndex(
      subtab,
      showsTorrents: showsTorrents,
      showsWatching: showsWatching,
    );
    if (targetIndex == null) {
      throw AgentError.subtabUnavailable(
        subtab.name,
        availableSubtabs: [for (final s in available) s.name],
      );
    }

    final tourKeys = container.read(appTourKeysProvider);
    if (tourKeys.activityTabBarKey.currentContext == null) {
      await waitForFrame();
    }
    final tabBarContext = tourKeys.activityTabBarKey.currentContext;
    final controller = tabBarContext != null && tabBarContext.mounted
        ? DefaultTabController.maybeOf(tabBarContext)
        : null;
    if (controller == null || targetIndex >= controller.length) {
      throw AgentError.subtabUnavailable(
        subtab.name,
        availableSubtabs: [for (final s in available) s.name],
      );
    }

    controller.index = targetIndex;
    onStateMutated();
    await waitForFrame();
    return {
      'subtab': subtab.name,
      'index': targetIndex,
      'availableSubtabs': [for (final s in available) s.name],
    };
  }

  // ---- Reads --------------------------------------------------------------

  Future<Map<String, dynamic>> _moviesList(Map<String, dynamic> params) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    final search = _optionalString(params, 'search')?.trim().toLowerCase();
    if (refresh) {
      container.invalidate(moviesProvider);
    }
    final movies = await container.read(moviesProvider.future);
    final filtered = search == null || search.isEmpty
        ? movies
        : movies
              .where(
                (m) =>
                    m.title.toLowerCase().contains(search) ||
                    m.sortTitle.toLowerCase().contains(search),
              )
              .toList();
    return {
      'items': filtered.map(AgentDtos.movie).toList(),
      'total': filtered.length,
    };
  }

  Future<Map<String, dynamic>> _seriesList(Map<String, dynamic> params) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    final search = _optionalString(params, 'search')?.trim().toLowerCase();
    if (refresh) {
      container.invalidate(seriesProvider);
    }
    final series = await container.read(seriesProvider.future);
    final filtered = search == null || search.isEmpty
        ? series
        : series
              .where(
                (s) =>
                    s.title.toLowerCase().contains(search) ||
                    s.sortTitle.toLowerCase().contains(search),
              )
              .toList();
    return {
      'items': filtered.map(AgentDtos.series).toList(),
      'total': filtered.length,
    };
  }

  Future<Map<String, dynamic>> _calendarList(
    Map<String, dynamic> params,
  ) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    if (refresh) {
      providerCache.evict(calendarProvider);
      container.invalidate(calendarProvider);
    }
    final events = await providerCache.keepAliveAndReadFuture(
      calendarProvider,
      calendarProvider.future,
    );
    final loadStatus = container.read(calendarProvider.notifier).loadStatus;
    return {
      'items': events.map(AgentDtos.calendarEvent).toList(),
      'total': events.length,
      'failures': loadStatus.failures.map(AgentDtos.calendarFailure).toList(),
    };
  }

  Future<Map<String, dynamic>> _queueList(Map<String, dynamic> params) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    if (refresh) {
      providerCache.evict(queueProvider);
      container.invalidate(queueProvider);
    }
    final items = await providerCache.keepAliveAndReadFuture(
      queueProvider,
      queueProvider.future,
    );
    final failures = container.read(queueProvider.notifier).failures;
    return {
      'items': items.map(AgentDtos.queueItem).toList(),
      'total': items.length,
      'failures': failures.map(AgentDtos.instanceLoadFailure).toList(),
    };
  }

  Future<Map<String, dynamic>> _watchingList(
    Map<String, dynamic> params,
  ) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    if (refresh) {
      providerCache.evict(watchingItemsProvider);
      container.invalidate(watchingItemsProvider);
    }
    final feed = await providerCache.keepAliveAndReadFuture(
      watchingItemsProvider,
      watchingItemsProvider.future,
    );
    return AgentDtos.watchingFeed(feed);
  }

  Future<Map<String, dynamic>> _torrentsList(
    Map<String, dynamic> params,
  ) async {
    final refresh = _optionalBool(params, 'refresh') ?? false;
    final torrents = await _loadTorrentsGuarded(refresh: refresh);
    return {
      'items': torrents.map(AgentDtos.torrent).toList(),
      'total': torrents.length,
    };
  }

  Future<Map<String, dynamic>> _torrentsRetryAuth() async {
    final instance = container.read(currentQBittorrentInstanceProvider);
    if (instance == null) {
      throw AgentError.noInstance('qbittorrent');
    }
    qbitAuthLock.clear();
    container.read(qbittorrentServiceProvider)?.allowAuthenticationRetry();
    providerCache.evict(qbittorrentTorrentsProvider);
    container.invalidate(qbittorrentTorrentsProvider);

    final torrents = await _loadTorrentsGuarded(refresh: false);
    onStateMutated();
    return {
      'retried': true,
      'instanceId': instance.id,
      'total': torrents.length,
      'items': torrents.map(AgentDtos.torrent).toList(),
    };
  }

  /// Reads history directly from configured repositories with isolated filters
  /// and per-instance pagination cursors, without touching global UI filter
  /// providers (`historyEventTypeFilterProvider` /
  /// `historyInstanceFilterProvider`).
  ///
  /// The returned `cursors` hold only instances with a page left to load, and
  /// a request carrying `cursors` skips every instance missing from it.
  Future<Map<String, dynamic>> _historyList(Map<String, dynamic> params) async {
    final rawEventType = _optionalString(params, 'eventType');
    HistoryEventType? eventType;
    if (rawEventType != null) {
      eventType = HistoryEventType.values
          .where((e) => e != HistoryEventType.unknown && e.name == rawEventType)
          .firstOrNull;
      if (eventType == null) {
        throw AgentError.invalidParams(
          'Invalid eventType "$rawEventType".',
          details: {
            'allowed': [
              for (final e in HistoryEventType.values)
                if (e != HistoryEventType.unknown) e.name,
            ],
          },
        );
      }
    }

    final instanceFilter = _optionalString(params, 'instanceId');
    final hasCursors = params['cursors'] != null;
    final defaultPage = _optionalInt(params, 'page') ?? 1;
    final pageSize =
        _optionalInt(params, 'pageSize') ?? agentHistoryDefaultPageSize;
    if (defaultPage < 1 || pageSize < 1 || pageSize > 100) {
      throw AgentError.invalidParams(
        'page must be >= 1 and pageSize must be between 1 and 100.',
      );
    }

    final requestedCursors = <String, int>{};
    final rawCursors = params['cursors'];
    if (rawCursors != null) {
      if (rawCursors is! Map) {
        throw AgentError.invalidParams('cursors must be an object.');
      }
      for (final entry in rawCursors.entries) {
        final value = entry.value;
        if (entry.key is! String || value is! int || value < 1) {
          throw AgentError.invalidParams(
            'Each cursor must map an instanceId to a positive integer page.',
          );
        }
        requestedCursors[entry.key as String] = value;
      }
    }

    bool isRequested(Instance instance) =>
        (instanceFilter == null || instance.id == instanceFilter) &&
        (!hasCursors || requestedCursors.containsKey(instance.id));

    final radarrInstances = container
        .read(instancesByTypeProvider(InstanceType.radarr))
        .where(isRequested)
        .toList();
    final sonarrInstances = container
        .read(instancesByTypeProvider(InstanceType.sonarr))
        .where(isRequested)
        .toList();

    final events = <HistoryEvent>[];
    final failures = <InstanceLoadFailure>[];
    final nextCursors = <String, int>{};
    var anyHasMore = false;

    Future<void> loadForInstance(
      Instance instance,
      Future<HistoryPage> Function(int page) loader,
    ) async {
      final page = requestedCursors[instance.id] ?? defaultPage;
      try {
        final historyPage = await loader(page);
        events.addAll(
          historyPage.records.map((e) => e.copyWith(instanceId: instance.id)),
        );
        if (historyPage.hasMore) {
          anyHasMore = true;
          nextCursors[instance.id] = page + 1;
        }
      } catch (error) {
        failures.add(
          InstanceLoadFailure(
            instanceId: instance.id,
            instanceType: instance.type,
            instanceLabel: instance.label,
            message: redactErrorMessage(error),
          ),
        );
        nextCursors[instance.id] = page;
      }
    }

    await Future.wait([
      for (final instance in radarrInstances)
        loadForInstance(
          instance,
          (page) => container
              .read(movieRepositoryForInstanceProvider(instance))
              .getHistory(page: page, pageSize: pageSize, eventType: eventType),
        ),
      for (final instance in sonarrInstances)
        loadForInstance(
          instance,
          (page) => container
              .read(seriesRepositoryForInstanceProvider(instance))
              .getHistory(page: page, pageSize: pageSize, eventType: eventType),
        ),
    ]);

    events.sort((a, b) => b.date.compareTo(a.date));

    return {
      'items': events.map(AgentDtos.historyEvent).toList(),
      'total': events.length,
      'hasMore': anyHasMore,
      'cursors': nextCursors,
      'failures': failures.map(AgentDtos.instanceLoadFailure).toList(),
    };
  }

  // ---- Instances ----------------------------------------------------------

  Future<Map<String, dynamic>> _instancesAdd(
    Map<String, dynamic> params,
  ) async {
    final typeName = _requireString(params, 'type');
    final type = InstanceType.values
        .where((t) => t.name == typeName)
        .firstOrNull;
    if (type == null) {
      throw AgentError.invalidParams(
        'Invalid instance type "$typeName".',
        details: {
          'allowed': [for (final t in InstanceType.values) t.name],
        },
      );
    }

    final label = _requireString(params, 'label').trim();
    final url = _requireString(params, 'url').trim();
    final alternativeUrl = _optionalString(params, 'alternativeUrl')?.trim();
    final modeName = _optionalString(params, 'mode') ?? 'normal';
    final mode = InstanceMode.values
        .where((m) => m.name == modeName)
        .firstOrNull;
    if (mode == null) {
      throw AgentError.invalidParams('Invalid mode "$modeName".');
    }

    var apiKey = _optionalString(params, 'apiKey')?.trim() ?? '';
    final username = _optionalString(params, 'username')?.trim();
    final password = _optionalString(params, 'password');

    final headers = <InstanceHeader>[];
    final rawHeaders = params['headers'];
    if (rawHeaders != null) {
      if (rawHeaders is! List) {
        throw AgentError.invalidParams('headers must be an array.');
      }
      for (final entry in rawHeaders) {
        if (entry is! Map ||
            entry['name'] is! String ||
            entry['value'] is! String) {
          throw AgentError.invalidParams(
            'Each header must contain string "name" and "value".',
          );
        }
        headers.add(
          InstanceHeader(
            name: entry['name'] as String,
            value: entry['value'] as String,
          ),
        );
      }
    }

    if (username != null && username.isNotEmpty && password != null) {
      if (type == InstanceType.qbittorrent && apiKey.isEmpty) {
        apiKey = '$username:$password';
      } else if (type == InstanceType.jellyfin && apiKey.isEmpty) {
        final encoded = base64Encode(utf8.encode('$username:$password'));
        headers.add(
          InstanceHeader(name: 'Authorization', value: 'Basic $encoded'),
        );
      }
    }

    final instance = Instance(
      type: type,
      mode: mode,
      label: label,
      url: url,
      alternativeUrl: alternativeUrl != null && alternativeUrl.isNotEmpty
          ? alternativeUrl
          : null,
      apiKey: apiKey,
      headers: headers,
    );

    try {
      final saved = await container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(instance);
      if (type == InstanceType.qbittorrent) {
        qbitAuthLock.clear();
        confirmStore.invalidateAll();
      }
      onStateMutated();
      return {'instance': AgentDtos.instance(saved)};
    } on VaultKeyUnavailable {
      throw AgentError.vaultUnavailable();
    }
  }

  // ---- Phase 2 Write Actions ----------------------------------------------

  Future<Map<String, dynamic>> _torrentsSetPaused(
    Map<String, dynamic> params, {
    required bool paused,
  }) async {
    final requestedHashes = _requireStringList(params, 'hashes');
    final (instance, service) = _requireQBittorrentServiceGuarded();

    try {
      final torrents = await _loadTorrentsGuarded(refresh: true);
      final liveByHash = {
        for (final torrent in torrents) torrent.hash.toLowerCase(): torrent,
      };
      final missing = <String>[
        for (final hash in requestedHashes)
          if (!liveByHash.containsKey(hash.toLowerCase())) hash,
      ];
      if (missing.isNotEmpty) {
        throw AgentError.notFound(
          'Some requested torrent hashes were not found.',
          details: {'missingHashes': missing},
        );
      }

      final hashes = [for (final hash in requestedHashes) hash.toLowerCase()];
      if (paused) {
        await service.pauseTorrents(hashes);
      } else {
        await service.resumeTorrents(hashes);
      }

      final settleResult = await waitForTorrentPauseSettle(
        hashes: hashes,
        paused: paused,
        fetchTorrents: () => service.getTorrents(),
        delay: settleDelay,
      );

      if (container.exists(qbittorrentTorrentsProvider)) {
        container.invalidate(qbittorrentTorrentsProvider);
      }
      onStateMutated();

      return {
        'hashes': hashes,
        'paused': paused,
        'settled': settleResult.settled,
        'attempts': settleResult.attempts,
        'unsettledHashes': settleResult.unsettledHashes,
      };
    } on UnauthorizedError catch (error) {
      qbitAuthLock.recordUnauthorized(instance.id, error);
      providerCache.evict(qbittorrentTorrentsProvider);
      throw AgentError.upstreamUnauthorized(error.message, {
        'cachedAuthLock': true,
        'instanceId': instance.id,
      });
    }
  }

  /// Two-step bulk delete of torrents with files (`torrents.delete`).
  ///
  /// Uses the pure rules in `torrent_deletion_rules.dart` shared with
  /// `BatchActionsHandler.deleteTorrentsWithFiles`.
  Future<Map<String, dynamic>> _torrentsDelete(
    Map<String, dynamic> params,
  ) async {
    final confirmToken = _optionalString(params, 'confirmToken');
    final instance = _requireQBittorrentServiceGuarded().$1;
    final minimumSeedingDays = container
        .read(settingsProvider)
        .minimumSeedingDays;

    if (confirmToken == null) {
      final hashes = _requireStringList(params, 'hashes');
      final torrents = await _loadTorrentsGuarded(refresh: true);
      final byHash = {for (final t in torrents) t.hash.toLowerCase(): t};
      final matched = <Torrent>[];
      final missing = <String>[];
      for (final hash in hashes) {
        final found = byHash[hash.toLowerCase()];
        if (found == null) {
          missing.add(hash);
        } else {
          matched.add(found);
        }
      }
      if (missing.isNotEmpty) {
        throw AgentError.notFound(
          'Some requested torrent hashes were not found.',
          details: {'missingHashes': missing},
        );
      }

      final plan = planTorrentBulkDelete(
        matched,
        minimumSeedingDays: minimumSeedingDays,
      );
      final record = confirmStore.issue(
        action: 'torrents.delete',
        targets: [for (final t in plan.torrents) t.hash.toLowerCase()],
        qbittorrentInstanceId: instance.id,
        minimumSeedingDays: minimumSeedingDays,
        destinationFingerprint: _destinationFingerprint(instance),
        belowThresholdHashes: plan.belowThresholdHashes,
        params: const {'deleteFiles': true},
      );

      return {
        'requiresConfirmation': true,
        'confirmToken': record.token,
        'expiresInSeconds': confirmStore.ttl.inSeconds,
        'plan': {
          'action': 'torrents.delete',
          'instanceId': instance.id,
          'deleteFiles': true,
          'minimumSeedingDays': minimumSeedingDays,
          'requiresSeedingAction': plan.requiresSeedingAction,
          'torrents': plan.torrents.map(AgentDtos.torrent).toList(),
          'belowThreshold': plan.belowThreshold.map(AgentDtos.torrent).toList(),
        },
      };
    }

    // Step 2: validate optional seedingAction before consuming token.
    final rawSeedingAction = _optionalString(params, 'seedingAction');
    SeedingAction? parsedSeedingAction;
    if (rawSeedingAction != null) {
      if (rawSeedingAction == SeedingAction.keepBelowThreshold.name) {
        parsedSeedingAction = SeedingAction.keepBelowThreshold;
      } else if (rawSeedingAction == SeedingAction.deleteAll.name) {
        parsedSeedingAction = SeedingAction.deleteAll;
      } else {
        throw AgentError.invalidParams(
          'Invalid seedingAction "$rawSeedingAction".',
          details: {
            'allowed': const ['keepBelowThreshold', 'deleteAll'],
          },
        );
      }
    }

    final expectedTargets = params.containsKey('hashes')
        ? _requireStringList(
            params,
            'hashes',
          ).map((h) => h.toLowerCase()).toList()
        : null;

    // Pre-flight the token binding and the live seeding snapshot before
    // consuming it. A torrent that was above the threshold at step 1 can fall
    // below it before step 2; deleting its files then without an explicit
    // seedingAction decision must fail closed while keeping the token usable
    // for a corrected retry. Context is re-read after the async load so a
    // configuration, instance or minimumSeedingDays change during I/O is
    // caught before consuming or deleting.
    var context = _readQbitExecutionContext();
    final preview = confirmStore.peekBound(
      token: confirmToken,
      action: 'torrents.delete',
      currentQBittorrentInstanceId: context.instance.id,
      currentMinimumSeedingDays: context.minimumSeedingDays,
      currentDestinationFingerprint: context.destinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: const {'deleteFiles': true},
    );
    List<Torrent>? preflightTorrents;
    if (preview != null) {
      final loadFingerprint = context.destinationFingerprint;
      preflightTorrents = await _loadTorrentsGuarded(refresh: true);
      context = _readQbitExecutionContext();
      final postLoadPreview = loadFingerprint == context.destinationFingerprint
          ? confirmStore.peekBound(
              token: confirmToken,
              action: 'torrents.delete',
              currentQBittorrentInstanceId: context.instance.id,
              currentMinimumSeedingDays: context.minimumSeedingDays,
              currentDestinationFingerprint: context.destinationFingerprint,
              expectedTargets: expectedTargets,
              expectedParams: const {'deleteFiles': true},
            )
          : null;
      if (postLoadPreview != null) {
        final preflightByHash = {
          for (final t in preflightTorrents) t.hash.toLowerCase(): t,
        };
        final preflightTargets = [
          for (final hash in postLoadPreview.targets)
            if (preflightByHash.containsKey(hash)) preflightByHash[hash]!,
        ];
        final newBelowThreshold = _belowThresholdHashes(
          preflightTargets,
          minimumSeedingDays: context.minimumSeedingDays,
        ).difference(postLoadPreview.belowThresholdHashes);
        if (newBelowThreshold.isNotEmpty && parsedSeedingAction == null) {
          throw AgentError.invalidParams(
            'Torrents fell below minimumSeedingDays after confirmation was '
            'issued; an explicit seedingAction ("keepBelowThreshold" or '
            '"deleteAll") is required.',
            details: {
              'newBelowThresholdHashes': newBelowThreshold.toList()..sort(),
              'requiresSeedingAction': true,
            },
          );
        }
      }
    }

    final record = confirmStore.consume(
      token: confirmToken,
      action: 'torrents.delete',
      currentQBittorrentInstanceId: context.instance.id,
      currentMinimumSeedingDays: context.minimumSeedingDays,
      currentDestinationFingerprint: context.destinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: const {'deleteFiles': true},
      validateBeforeConsume: (candidate) {
        if (candidate.belowThresholdHashes.isNotEmpty &&
            parsedSeedingAction == null) {
          throw AgentError.invalidParams(
            'seedingAction ("keepBelowThreshold" or "deleteAll") is required '
            'when torrents are below minimumSeedingDays.',
          );
        }
      },
    );

    final liveInstance = context.instance;
    final liveService = context.service;
    final liveMinimumSeedingDays = context.minimumSeedingDays;
    final action = parsedSeedingAction ?? SeedingAction.deleteAll;
    final currentTorrents =
        preflightTorrents ?? await _loadTorrentsGuarded(refresh: true);
    final byHash = {for (final t in currentTorrents) t.hash.toLowerCase(): t};
    final boundTorrents = [
      for (final hash in record.targets)
        if (byHash.containsKey(hash)) byHash[hash]!,
    ];

    // keepBelowThreshold protects both the step-1 snapshot and any torrent
    // that crossed below the threshold by step 2.
    final effectiveBelowThresholdHashes =
        action == SeedingAction.keepBelowThreshold
        ? {
            ...record.belowThresholdHashes,
            ..._belowThresholdHashes(
              boundTorrents,
              minimumSeedingDays: liveMinimumSeedingDays,
            ),
          }
        : record.belowThresholdHashes;

    final targetsToDelete = resolveTorrentBulkDeleteTargets(
      boundTorrents,
      belowThresholdHashes: effectiveBelowThresholdHashes,
      action: action,
    );
    final deleteHashes = [for (final t in targetsToDelete) t.hash];
    final deleteSet = {for (final h in deleteHashes) h.toLowerCase()};
    final keptHashes = [
      for (final t in boundTorrents)
        if (!deleteSet.contains(t.hash.toLowerCase())) t.hash,
    ];

    if (deleteHashes.isNotEmpty) {
      final beforeDelete = _readQbitExecutionContext();
      if (beforeDelete.destinationFingerprint !=
              record.destinationFingerprint ||
          beforeDelete.minimumSeedingDays != record.minimumSeedingDays ||
          beforeDelete.instance.id != record.qbittorrentInstanceId) {
        throw AgentError.confirmTokenMismatch(
          'Destination configuration or minimumSeedingDays changed before '
          'removal.',
        );
      }
      try {
        await liveService.deleteTorrents(deleteHashes, deleteFiles: true);
      } on UnauthorizedError catch (error) {
        qbitAuthLock.recordUnauthorized(liveInstance.id, error);
        providerCache.evict(qbittorrentTorrentsProvider);
        throw AgentError.upstreamUnauthorized(error.message, {
          'cachedAuthLock': true,
          'instanceId': liveInstance.id,
        });
      }
    }

    if (container.exists(qbittorrentTorrentsProvider)) {
      container.invalidate(qbittorrentTorrentsProvider);
    }
    await _invalidateQueueAfterTorrentMutation();
    onStateMutated();

    return {
      'confirmed': true,
      'seedingAction': action.name,
      'deleteFiles': true,
      'deletedHashes': deleteHashes,
      'keptHashes': keptHashes,
    };
  }

  /// Two-step single torrent removal (`torrents.remove`).
  ///
  /// Uses the pure rules in `torrent_deletion_rules.dart` shared with
  /// `TorrentDetailsSheet._confirmDelete`.
  Future<Map<String, dynamic>> _torrentsRemove(
    Map<String, dynamic> params,
  ) async {
    final confirmToken = _optionalString(params, 'confirmToken');
    final instance = _requireQBittorrentServiceGuarded().$1;
    final minimumSeedingDays = container
        .read(settingsProvider)
        .minimumSeedingDays;

    if (confirmToken == null) {
      final hash = _requireString(params, 'hash').trim();
      final deleteFiles = _requireBool(params, 'deleteFiles');
      final torrents = await _loadTorrentsGuarded(refresh: true);
      final target = torrents
          .where((t) => t.hash.toLowerCase() == hash.toLowerCase())
          .firstOrNull;
      if (target == null) {
        throw AgentError.notFound(
          'Torrent "$hash" was not found.',
          details: {'hash': hash},
        );
      }

      final plan = planSingleTorrentRemove(
        target,
        deleteFiles: deleteFiles,
        minimumSeedingDays: minimumSeedingDays,
      );
      final record = confirmStore.issue(
        action: 'torrents.remove',
        targets: [target.hash.toLowerCase()],
        qbittorrentInstanceId: instance.id,
        minimumSeedingDays: minimumSeedingDays,
        destinationFingerprint: _destinationFingerprint(instance),
        belowThresholdHashes: plan.needsSeedingWarning
            ? {target.hash.toLowerCase()}
            : const {},
        params: {
          'deleteFiles': deleteFiles,
          'needsSeedingWarning': plan.needsSeedingWarning,
        },
      );

      return {
        'requiresConfirmation': true,
        'confirmToken': record.token,
        'expiresInSeconds': confirmStore.ttl.inSeconds,
        'plan': {
          'action': 'torrents.remove',
          'instanceId': instance.id,
          'hash': target.hash,
          'name': target.name,
          'deleteFiles': plan.deleteFiles,
          'needsSeedingWarning': plan.needsSeedingWarning,
          'minimumSeedingDays': plan.minimumSeedingDays,
        },
      };
    }

    final expectedTargets = params.containsKey('hash')
        ? [_requireString(params, 'hash').trim().toLowerCase()]
        : null;
    final expectedParams = <String, dynamic>{
      if (params.containsKey('deleteFiles'))
        'deleteFiles': _requireBool(params, 'deleteFiles'),
    };

    // Pre-flight existence and seeding-warning state before consuming the
    // token. If the torrent disappeared or crossed below minimumSeedingDays
    // after step 1, fail closed while keeping the token available for a
    // corrected retry. Context is re-read after the async load so changes to
    // the instance, destination config or minimumSeedingDays during I/O
    // invalidate the token before any removal.
    var context = _readQbitExecutionContext();
    final preview = confirmStore.peekBound(
      token: confirmToken,
      action: 'torrents.remove',
      currentQBittorrentInstanceId: context.instance.id,
      currentMinimumSeedingDays: context.minimumSeedingDays,
      currentDestinationFingerprint: context.destinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: expectedParams.isEmpty ? null : expectedParams,
    );
    if (preview != null) {
      final previewHash = preview.targets.single;
      final loadFingerprint = context.destinationFingerprint;
      final liveTorrents = await _loadTorrentsGuarded(refresh: true);
      context = _readQbitExecutionContext();
      final postLoadPreview = loadFingerprint == context.destinationFingerprint
          ? confirmStore.peekBound(
              token: confirmToken,
              action: 'torrents.remove',
              currentQBittorrentInstanceId: context.instance.id,
              currentMinimumSeedingDays: context.minimumSeedingDays,
              currentDestinationFingerprint: context.destinationFingerprint,
              expectedTargets: expectedTargets,
              expectedParams: expectedParams.isEmpty ? null : expectedParams,
            )
          : null;
      if (postLoadPreview != null) {
        final liveTarget = liveTorrents
            .where((t) => t.hash.toLowerCase() == previewHash)
            .firstOrNull;
        if (liveTarget == null) {
          throw AgentError.notFound(
            'Torrent "$previewHash" is no longer available.',
            details: {
              'hash': previewHash,
              'missingHashes': [previewHash],
            },
          );
        }
        final previewDeleteFiles = preview.params['deleteFiles'] as bool;
        final nowNeedsWarning = planSingleTorrentRemove(
          liveTarget,
          deleteFiles: previewDeleteFiles,
          minimumSeedingDays: context.minimumSeedingDays,
        ).needsSeedingWarning;
        final alreadyWarned = preview.belowThresholdHashes.contains(
          previewHash,
        );
        if (nowNeedsWarning && !alreadyWarned) {
          final newBelowThreshold = _belowThresholdHashes([
            liveTarget,
          ], minimumSeedingDays: context.minimumSeedingDays).toList()..sort();
          throw AgentError.invalidParams(
            'Torrent "$previewHash" is now below minimumSeedingDays and '
            'requires a new seeding warning confirmation.',
            details: {
              'hash': previewHash,
              'needsSeedingWarning': true,
              'requiresNewConfirmation': true,
              'newBelowThresholdHashes': newBelowThreshold,
            },
          );
        }
      }
    }

    final record = confirmStore.consume(
      token: confirmToken,
      action: 'torrents.remove',
      currentQBittorrentInstanceId: context.instance.id,
      currentMinimumSeedingDays: context.minimumSeedingDays,
      currentDestinationFingerprint: context.destinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: expectedParams.isEmpty ? null : expectedParams,
    );

    final hash = record.targets.single;
    final deleteFiles = record.params['deleteFiles'] as bool;
    final beforeDelete = _readQbitExecutionContext();
    if (beforeDelete.destinationFingerprint != record.destinationFingerprint ||
        beforeDelete.minimumSeedingDays != record.minimumSeedingDays ||
        beforeDelete.instance.id != record.qbittorrentInstanceId) {
      throw AgentError.confirmTokenMismatch(
        'Destination configuration or minimumSeedingDays changed before '
        'removal.',
      );
    }
    try {
      await context.service.deleteTorrents([hash], deleteFiles: deleteFiles);
    } on UnauthorizedError catch (error) {
      qbitAuthLock.recordUnauthorized(context.instance.id, error);
      providerCache.evict(qbittorrentTorrentsProvider);
      throw AgentError.upstreamUnauthorized(error.message, {
        'cachedAuthLock': true,
        'instanceId': context.instance.id,
      });
    }

    if (container.exists(qbittorrentTorrentsProvider)) {
      container.invalidate(qbittorrentTorrentsProvider);
    }
    await _invalidateQueueAfterTorrentMutation();
    onStateMutated();

    return {'confirmed': true, 'removedHash': hash, 'deleteFiles': deleteFiles};
  }

  /// Two-step queue item removal (`queue.remove`).
  ///
  /// Uses the pure rules in `torrent_deletion_rules.dart` shared with
  /// `QueueItemSheet._handleRemove` (no seeding check; explicit flags).
  ///
  /// Both stages read the target destination queue directly. Cached
  /// [queueProvider] data is never used, because that provider can keep
  /// previous items after a failed fetch.
  Future<Map<String, dynamic>> _queueRemove(Map<String, dynamic> params) async {
    final confirmToken = _optionalString(params, 'confirmToken');

    if (confirmToken == null) {
      final id = _requireInt(params, 'id');
      final instanceId = _requireString(params, 'instanceId').trim();
      final removeFromClient = _requireBool(params, 'removeFromClient');
      final blocklist = _requireBool(params, 'blocklist');
      final skipRedownload = _requireBool(params, 'skipRedownload');

      final snapshot = await _readBoundQueueItem(
        instanceId: instanceId,
        id: id,
      );
      final plan = planQueueItemRemove(
        snapshot.item,
        removeFromClient: removeFromClient,
        blocklist: blocklist,
        skipRedownload: skipRedownload,
      );

      final targetKey = '$instanceId:$id';
      final record = confirmStore.issue(
        action: 'queue.remove',
        targets: [targetKey],
        destinationFingerprint: snapshot.destinationFingerprint,
        params: {
          ..._queueItemIdentity(snapshot.item),
          'removeFromClient': plan.removeFromClient,
          'blocklist': plan.blocklist,
          'skipRedownload': plan.skipRedownload,
        },
      );

      return {
        'requiresConfirmation': true,
        'confirmToken': record.token,
        'expiresInSeconds': confirmStore.ttl.inSeconds,
        'plan': {
          'action': 'queue.remove',
          'item': AgentDtos.queueItem(plan.item),
          'removeFromClient': plan.removeFromClient,
          'blocklist': plan.blocklist,
          'skipRedownload': plan.skipRedownload,
        },
      };
    }

    List<String>? expectedTargets;
    if (params.containsKey('id') || params.containsKey('instanceId')) {
      final id = _requireInt(params, 'id');
      final instanceId = _requireString(params, 'instanceId').trim();
      expectedTargets = ['$instanceId:$id'];
    }
    final expectedParams = <String, dynamic>{
      if (params.containsKey('removeFromClient'))
        'removeFromClient': _requireBool(params, 'removeFromClient'),
      if (params.containsKey('blocklist'))
        'blocklist': _requireBool(params, 'blocklist'),
      if (params.containsKey('skipRedownload'))
        'skipRedownload': _requireBool(params, 'skipRedownload'),
    };

    final pending = confirmStore.peek(confirmToken);
    final candidateInstanceId =
        (pending?.params['instanceId'] ?? params['instanceId']) as String?;
    Instance? liveInstance;
    if (candidateInstanceId != null) {
      liveInstance = _findInstance(candidateInstanceId);
    }

    final preview = confirmStore.peekBound(
      token: confirmToken,
      action: 'queue.remove',
      currentDestinationFingerprint: liveInstance == null
          ? null
          : _destinationFingerprint(liveInstance),
      expectedTargets: expectedTargets,
      expectedParams: expectedParams.isEmpty ? null : expectedParams,
    );
    if (preview != null) {
      await _revalidateQueueRemoveTarget(
        record: preview,
        burnTokenOnMismatch: true,
        confirmToken: confirmToken,
        expectedTargets: expectedTargets,
        expectedParams: expectedParams.isEmpty ? null : expectedParams,
      );
      liveInstance = _findInstance(preview.params['instanceId'] as String);
    }

    final record = confirmStore.consume(
      token: confirmToken,
      action: 'queue.remove',
      currentDestinationFingerprint: liveInstance == null
          ? null
          : _destinationFingerprint(liveInstance),
      expectedTargets: expectedTargets,
      expectedParams: expectedParams.isEmpty ? null : expectedParams,
    );

    final id = record.params['id'] as int;
    final instanceId = record.params['instanceId'] as String;
    final removeFromClient = record.params['removeFromClient'] as bool;
    final blocklist = record.params['blocklist'] as bool;
    final skipRedownload = record.params['skipRedownload'] as bool;

    await _revalidateQueueRemoveTarget(
      record: record,
      burnTokenOnMismatch: false,
    );
    final beforeDelete = _requireQueueDestination(instanceId);
    if (_destinationFingerprint(beforeDelete) !=
        record.destinationFingerprint) {
      throw AgentError.confirmTokenMismatch(
        'Destination configuration changed before removal.',
      );
    }

    switch (beforeDelete.type) {
      case InstanceType.radarr:
        await container
            .read(movieRepositoryForInstanceProvider(beforeDelete))
            .deleteQueueItem(
              id,
              removeFromClient: removeFromClient,
              blocklist: blocklist,
              skipRedownload: skipRedownload,
            );
      case InstanceType.sonarr:
        await container
            .read(seriesRepositoryForInstanceProvider(beforeDelete))
            .deleteQueueItem(
              id,
              removeFromClient: removeFromClient,
              blocklist: blocklist,
              skipRedownload: skipRedownload,
            );
      case InstanceType.qbittorrent:
      case InstanceType.jellyfin:
        throw AgentError.invalidParams(
          'Queue removal is only supported for Radarr and Sonarr instances.',
        );
    }

    if (container.exists(queueProvider)) {
      await container.read(queueProvider.notifier).refresh();
    }
    onStateMutated();

    return {
      'confirmed': true,
      'removedId': id,
      'instanceId': instanceId,
      'removeFromClient': removeFromClient,
      'blocklist': blocklist,
      'skipRedownload': skipRedownload,
    };
  }

  // ---- Helpers ------------------------------------------------------------

  Set<String> _belowThresholdHashes(
    List<Torrent> torrents, {
    required int minimumSeedingDays,
  }) {
    final minimumSeconds = minimumSeedingDays * 86400;
    return {
      for (final torrent in torrents)
        if (isBelowSeedingThreshold(torrent, minimumSeconds))
          torrent.hash.toLowerCase(),
    };
  }

  (Instance, QBittorrentService) _requireQBittorrentServiceGuarded() {
    final instance = container.read(currentQBittorrentInstanceProvider);
    if (instance == null) {
      throw AgentError.noInstance('qbittorrent');
    }
    qbitAuthLock.ensureAllowed(instance.id);
    final service = container.read(qbittorrentServiceProvider);
    if (service == null) {
      throw AgentError.noInstance('qbittorrent');
    }
    return (instance, service);
  }

  _QbitExecutionContext _readQbitExecutionContext() {
    final (instance, service) = _requireQBittorrentServiceGuarded();
    return _QbitExecutionContext(
      instance: instance,
      service: service,
      minimumSeedingDays: container.read(settingsProvider).minimumSeedingDays,
      destinationFingerprint: _destinationFingerprint(instance),
    );
  }

  /// Drops the cached activity queue after a torrent removal.
  ///
  /// Radarr and Sonarr remove the matching queue item when the download
  /// client torrent disappears, so a later `queue.list` must not reuse the
  /// pre-delete snapshot kept by [AgentProviderCache]. History is read
  /// directly from the repositories, and Watching is a Jellyfin feed, so
  /// those providers do not need the same invalidation.
  Future<void> _invalidateQueueAfterTorrentMutation() async {
    providerCache.evict(queueProvider);
    container.invalidate(queueProvider);
    if (container.exists(queueProvider)) {
      await container.read(queueProvider.notifier).refresh();
    }
  }

  /// Returns the currently configured instance with [instanceId], if any.
  Instance? _findInstance(String instanceId) {
    return container
        .read(instancesProvider)
        .instances
        .where((candidate) => candidate.id == instanceId)
        .firstOrNull;
  }

  /// Resolves the live Radarr or Sonarr instance that owns a queue item.
  Instance _requireQueueDestination(String instanceId) {
    final instance = _findInstance(instanceId);
    if (instance == null) {
      throw AgentError.notFound(
        'Instance "$instanceId" is no longer configured.',
        details: {'instanceId': instanceId},
      );
    }
    switch (instance.type) {
      case InstanceType.radarr:
      case InstanceType.sonarr:
        return instance;
      case InstanceType.qbittorrent:
      case InstanceType.jellyfin:
        throw AgentError.invalidParams(
          'Queue removal is only supported for Radarr and Sonarr instances.',
        );
    }
  }

  /// Reads every queue page from [instance] and fails if the destination
  /// cannot be queried. Never falls back to cached activity-provider data.
  Future<List<QueueItem>> _fetchQueueItemsForDestination(
    Instance instance,
  ) async {
    Future<QueueItems> loadPage(int page, int pageSize) {
      switch (instance.type) {
        case InstanceType.radarr:
          return container
              .read(movieRepositoryForInstanceProvider(instance))
              .getQueue(page: page, pageSize: pageSize);
        case InstanceType.sonarr:
          return container
              .read(seriesRepositoryForInstanceProvider(instance))
              .getQueue(page: page, pageSize: pageSize);
        case InstanceType.qbittorrent:
        case InstanceType.jellyfin:
          throw AgentError.invalidParams(
            'Queue removal is only supported for Radarr and Sonarr instances.',
          );
      }
    }

    final itemsById = <int, QueueItem>{};
    var fetchedRecordCount = 0;
    var page = 1;
    while (true) {
      final queue = await loadPage(page, ApiConstants.queuePageSize);
      fetchedRecordCount += queue.records.length;
      for (final item in queue.records) {
        itemsById[item.id] = item.copyWith(
          instanceId: instance.id,
          instanceType: instance.type,
        );
      }
      if (fetchedRecordCount >= queue.totalRecords || queue.records.isEmpty) {
        return itemsById.values.toList();
      }
      page++;
    }
  }

  /// Identity fields bound into a `queue.remove` confirmation token.
  Map<String, dynamic> _queueItemIdentity(QueueItem item) {
    return {
      'id': item.id,
      'instanceId': item.instanceId,
      'instanceType': item.instanceType?.name,
      'downloadId': item.downloadId,
      'title': item.title,
      'movieId': item.movieId,
      'seriesId': item.seriesId,
      'episodeId': item.episodeId,
    };
  }

  /// Whether [item] still matches the identity frozen in a confirmation token.
  bool _queueItemIdentityMatches(
    QueueItem item,
    Map<String, dynamic> expected,
  ) {
    final actual = _queueItemIdentity(item);
    for (final entry in actual.entries) {
      if (expected[entry.key] != entry.value) return false;
    }
    return true;
  }

  /// Fresh destination read bound to the live instance fingerprint.
  ///
  /// Throws when the destination cannot be read, the configuration changes
  /// during I/O, or [id] is absent from the successful response.
  Future<_QueueRemoveSnapshot> _readBoundQueueItem({
    required String instanceId,
    required int id,
  }) async {
    final instance = _requireQueueDestination(instanceId);
    final fingerprint = _destinationFingerprint(instance);
    final items = await _fetchQueueItemsForDestination(instance);
    final liveInstance = _requireQueueDestination(instanceId);
    final liveFingerprint = _destinationFingerprint(liveInstance);
    if (liveFingerprint != fingerprint) {
      throw AgentError.confirmTokenMismatch(
        'Destination configuration changed while reading the queue.',
      );
    }

    final target = items
        .where((item) => item.id == id && item.instanceId == instanceId)
        .firstOrNull;
    if (target == null) {
      throw AgentError.notFound(
        'Queue item $id for instance "$instanceId" was not found.',
        details: {'id': id, 'instanceId': instanceId},
      );
    }
    return _QueueRemoveSnapshot(
      instance: liveInstance,
      item: target,
      destinationFingerprint: liveFingerprint,
    );
  }

  /// Re-reads the destination queue and checks fingerprint plus item identity.
  ///
  /// Fetch failures propagate without consuming a still-pending token. A
  /// missing item fails closed with [AgentError.notFound] and also keeps the
  /// token. Configuration or identity mismatches burn the token when
  /// [burnTokenOnMismatch] is true.
  Future<_QueueRemoveSnapshot> _revalidateQueueRemoveTarget({
    required AgentConfirmRecord record,
    required bool burnTokenOnMismatch,
    String? confirmToken,
    List<String>? expectedTargets,
    Map<String, dynamic>? expectedParams,
  }) async {
    final id = record.params['id'] as int;
    final instanceId = record.params['instanceId'] as String;
    late final _QueueRemoveSnapshot snapshot;
    try {
      snapshot = await _readBoundQueueItem(instanceId: instanceId, id: id);
    } on AgentError catch (error) {
      if (burnTokenOnMismatch &&
          confirmToken != null &&
          error.code == AgentErrorCode.confirmTokenMismatch) {
        _burnQueueRemoveToken(
          confirmToken: confirmToken,
          instanceId: instanceId,
          expectedTargets: expectedTargets,
          expectedParams: expectedParams,
        );
      }
      rethrow;
    }
    final fingerprintMatches =
        snapshot.destinationFingerprint == record.destinationFingerprint;
    final identityMatches = _queueItemIdentityMatches(
      snapshot.item,
      record.params,
    );
    if (fingerprintMatches && identityMatches) {
      final beforeExecute = _requireQueueDestination(instanceId);
      if (_destinationFingerprint(beforeExecute) ==
          record.destinationFingerprint) {
        return _QueueRemoveSnapshot(
          instance: beforeExecute,
          item: snapshot.item,
          destinationFingerprint: record.destinationFingerprint!,
        );
      }
    }

    if (burnTokenOnMismatch && confirmToken != null) {
      _burnQueueRemoveToken(
        confirmToken: confirmToken,
        instanceId: instanceId,
        expectedTargets: expectedTargets,
        expectedParams: expectedParams,
      );
    }
    throw AgentError.confirmTokenMismatch(
      'Destination configuration or queue item identity changed; '
      'confirmation token invalidated.',
    );
  }

  /// Consumes [confirmToken] so a destination or identity mismatch cannot be
  /// retried with the same confirmation.
  void _burnQueueRemoveToken({
    required String confirmToken,
    required String instanceId,
    List<String>? expectedTargets,
    Map<String, dynamic>? expectedParams,
  }) {
    final liveInstance = _findInstance(instanceId);
    confirmStore.consume(
      token: confirmToken,
      action: 'queue.remove',
      currentDestinationFingerprint: liveInstance == null
          ? null
          : _destinationFingerprint(liveInstance),
      expectedTargets: expectedTargets,
      expectedParams: expectedParams,
    );
  }

  /// SHA-256 fingerprint of the effective destination identity and connection
  /// config. Secrets are hashed rather than stored in plaintext.
  String _destinationFingerprint(Instance instance) {
    final canonical = jsonEncode({
      'id': instance.id,
      'type': instance.type.name,
      'url': instance.url.trim(),
      'effectiveUrl': instance.effectiveUrl.trim(),
      'alternativeUrl': instance.alternativeUrl?.trim(),
      'connectionUrls': instance.connectionUrls,
      'apiKey': instance.apiKey,
      'headers': [
        for (final header in instance.headers)
          {'name': header.name, 'value': header.value},
      ],
      if (instance.userSession != null)
        'userSession': instance.userSession!.toJson(),
    });
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  Future<List<Torrent>> _loadTorrentsGuarded({required bool refresh}) async {
    final instance = container.read(currentQBittorrentInstanceProvider);
    if (instance == null) {
      throw AgentError.noInstance('qbittorrent');
    }
    qbitAuthLock.ensureAllowed(instance.id);
    if (refresh) {
      providerCache.evict(qbittorrentTorrentsProvider);
      container.invalidate(qbittorrentTorrentsProvider);
    }
    try {
      return await providerCache.keepAliveAndReadFuture(
        qbittorrentTorrentsProvider,
        qbittorrentTorrentsProvider.future,
      );
    } on UnauthorizedError catch (error) {
      qbitAuthLock.recordUnauthorized(instance.id, error);
      providerCache.evict(qbittorrentTorrentsProvider);
      throw AgentError.upstreamUnauthorized(error.message, {
        'cachedAuthLock': true,
        'instanceId': instance.id,
      });
    }
  }

  GoRouter _requireRouter() {
    final router = routerResolver();
    if (router == null) {
      throw const AgentError(
        statusCode: 503,
        code: AgentErrorCode.actionFailed,
        message: 'Application router is not initialized yet.',
        retryable: true,
      );
    }
    return router;
  }

  String _requireString(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value is! String || value.trim().isEmpty) {
      throw AgentError.invalidParams('"$key" must be a non-empty string.');
    }
    return value;
  }

  String? _optionalString(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value == null) return null;
    if (value is! String) {
      throw AgentError.invalidParams('"$key" must be a string.');
    }
    return value;
  }

  bool _requireBool(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value is! bool) {
      throw AgentError.invalidParams('"$key" must be a boolean.');
    }
    return value;
  }

  bool? _optionalBool(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value == null) return null;
    if (value is! bool) {
      throw AgentError.invalidParams('"$key" must be a boolean.');
    }
    return value;
  }

  int _requireInt(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value is! int) {
      throw AgentError.invalidParams('"$key" must be an integer.');
    }
    return value;
  }

  int? _optionalInt(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value == null) return null;
    if (value is! int) {
      throw AgentError.invalidParams('"$key" must be an integer.');
    }
    return value;
  }

  List<String> _requireStringList(Map<String, dynamic> params, String key) {
    final value = params[key];
    if (value is! List || value.isEmpty) {
      throw AgentError.invalidParams(
        '"$key" must be a non-empty list of strings.',
      );
    }
    final result = <String>[];
    for (final item in value) {
      if (item is! String || item.trim().isEmpty) {
        throw AgentError.invalidParams(
          'Every element of "$key" must be a non-empty string.',
        );
      }
      result.add(item.trim());
    }
    return result;
  }
}

class _QbitExecutionContext {
  final Instance instance;
  final QBittorrentService service;
  final int minimumSeedingDays;
  final String destinationFingerprint;

  const _QbitExecutionContext({
    required this.instance,
    required this.service,
    required this.minimumSeedingDays,
    required this.destinationFingerprint,
  });
}

/// Fresh queue item bound to the destination configuration that produced it.
class _QueueRemoveSnapshot {
  final Instance instance;
  final QueueItem item;
  final String destinationFingerprint;

  const _QueueRemoveSnapshot({
    required this.instance,
    required this.item,
    required this.destinationFingerprint,
  });
}
