import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';
import '../../core/services/logger_service.dart';
import 'data_providers.dart';
import 'instances_provider.dart';

/// Loads one page of logs from a selected Arr instance.
typedef LogPageLoader = Future<LogPage> Function({int page});

/// Configured Radarr and Sonarr instances that can provide server logs.
final arrLogInstancesProvider = Provider<List<Instance>>((ref) {
  final instances = ref.watch(
    instancesProvider.select((state) => state.instances),
  );
  return instances
      .where(
        (instance) =>
            instance.type == InstanceType.radarr ||
            instance.type == InstanceType.sonarr,
      )
      .toList(growable: false);
});

/// Explicit instance selected on the ARR Logs tab.
final selectedArrLogInstanceIdProvider = StateProvider<String?>((ref) => null);

/// Resolves the explicit log source, falling back to the active Arr instances.
final selectedArrLogInstanceProvider = Provider<Instance?>((ref) {
  final instances = ref.watch(arrLogInstancesProvider);
  final selectedId = ref.watch(selectedArrLogInstanceIdProvider);

  if (selectedId != null) {
    for (final instance in instances) {
      if (instance.id == selectedId) return instance;
    }
  }

  final currentRadarr = ref.watch(currentRadarrInstanceProvider);
  if (currentRadarr != null &&
      instances.any((instance) => instance.id == currentRadarr.id)) {
    return currentRadarr;
  }

  final currentSonarr = ref.watch(currentSonarrInstanceProvider);
  if (currentSonarr != null &&
      instances.any((instance) => instance.id == currentSonarr.id)) {
    return currentSonarr;
  }

  return instances.isEmpty ? null : instances.first;
});

/// Log loader bound to the instance selected on the ARR Logs tab.
final arrLogLoaderProvider = Provider<LogPageLoader?>((ref) {
  final instance = ref.watch(selectedArrLogInstanceProvider);
  if (instance != null) {
    switch (instance.type) {
      case InstanceType.radarr:
        final repository = ref.watch(
          movieRepositoryForInstanceProvider(instance),
        );
        return ({int page = 1}) => repository.getLogs(page: page);
      case InstanceType.sonarr:
        final repository = ref.watch(
          seriesRepositoryForInstanceProvider(instance),
        );
        return ({int page = 1}) => repository.getLogs(page: page);
      case InstanceType.qbittorrent:
      case InstanceType.jellyfin:
        return null;
    }
  }

  // Preserves compatibility for isolated provider tests and transitional states
  // while configured instances are still loading.
  final movieRepository = ref.watch(movieRepositoryProvider);
  if (movieRepository != null) {
    return ({int page = 1}) => movieRepository.getLogs(page: page);
  }
  final seriesRepository = ref.watch(seriesRepositoryProvider);
  if (seriesRepository != null) {
    return ({int page = 1}) => seriesRepository.getLogs(page: page);
  }
  return null;
});

/// Provider for fetching and paginating logs from the selected Arr instance.
final logsProvider = AsyncNotifierProvider<LogsNotifier, LogPage>(
  LogsNotifier.new,
);

/// Manages the state and pagination of system logs.
class LogsNotifier extends AsyncNotifier<LogPage> {
  int _generation = 0;
  bool _isLoadingNextPage = false;

  @override
  Future<LogPage> build() async {
    _generation++;
    _isLoadingNextPage = false;
    final loader = ref.watch(arrLogLoaderProvider);
    return _fetchLogs(loader: loader);
  }

  Future<LogPage> _fetchLogs({int page = 1, LogPageLoader? loader}) async {
    final selectedLoader = loader ?? ref.read(arrLogLoaderProvider);
    if (selectedLoader == null) {
      return const LogPage(page: 1, pageSize: 50, totalRecords: 0, records: []);
    }
    return selectedLoader(page: page);
  }

  /// Fetches the next page of logs and appends it to the current list.
  ///
  /// Guards against instance switches and overlapping scroll-driven requests
  /// via a generation token plus a single-flight flag, so a delayed response
  /// from a previous source can never overwrite freshly loaded logs. When the
  /// next page fails to load, the previous records are preserved and the state
  /// transitions to [AsyncError] instead of remaining in [AsyncLoading].
  Future<void> fetchNextPage() async {
    if (_isLoadingNextPage) return;
    final currentStatus = state;
    if (currentStatus.value == null) return;

    final currentPage = currentStatus.value!.page;
    final pageSize = currentStatus.value!.pageSize;
    final totalRecords = currentStatus.value!.totalRecords;

    if (currentPage * pageSize >= totalRecords) return;

    final generation = ++_generation;
    _isLoadingNextPage = true;
    try {
      state = AsyncLoading<LogPage>().copyWithPrevious(currentStatus);
      final nextPage = await _fetchLogs(page: currentPage + 1);
      if (generation != _generation) return;
      state = AsyncData(
        LogPage(
          page: nextPage.page,
          pageSize: nextPage.pageSize,
          totalRecords: nextPage.totalRecords,
          records: [...currentStatus.value!.records, ...nextPage.records],
        ),
      );
    } catch (error, stackTrace) {
      if (generation != _generation) return;
      logger.warning(
        '[LogsNotifier] Failed to load next log page',
        error,
        stackTrace,
      );
      state = AsyncError<LogPage>(
        error,
        stackTrace,
      ).copyWithPrevious(currentStatus);
    } finally {
      if (generation == _generation) {
        _isLoadingNextPage = false;
      }
    }
  }
}

/// Identifies the operation that failed while retrieving health information.
enum HealthConnectionOperation {
  /// Loading the server-reported health status failed.
  loadStatus,

  /// Starting a new server health check failed.
  runCheck,
}

/// Describes an operation that failed for a health source.
class HealthConnectionFailure {
  /// Creates a health connection failure.
  const HealthConnectionFailure({
    required this.service,
    required this.operation,
  });

  /// The service whose health operation failed.
  final String service;

  /// The operation that could not be completed.
  final HealthConnectionOperation operation;
}

/// Combines server-reported health checks with connection failures.
class HealthOverview {
  /// Creates a health overview.
  const HealthOverview({
    required this.configuredSourceCount,
    this.serverChecks = const [],
    this.connectionFailures = const [],
  });

  /// The number of configured services queried for health information.
  final int configuredSourceCount;

  /// Warnings and errors reported by the connected servers.
  final List<HealthCheck> serverChecks;

  /// Services whose health information could not be retrieved or refreshed.
  final List<HealthConnectionFailure> connectionFailures;
}

/// Represents the current operation or outcome of a server health check.
enum HealthProgressStage {
  /// Testing indexers that are currently reporting errors.
  indexers,

  /// Testing download clients that are currently reporting errors.
  clients,

  /// Requesting the server to run new health checks.
  starting,

  /// Waiting briefly after the server accepts the command.
  waiting,

  /// Reading the server-reported health status.
  loading,

  /// The status response has been received.
  completed,

  /// The current request failed.
  failed,
}

/// Exposes independent progress stages for each active Arr service.
final healthProgressProvider =
    StateProvider<Map<String, Set<HealthProgressStage>>>((ref) => const {});

/// Provider for fetching system health checks from all active instances.
final healthProvider = AsyncNotifierProvider<HealthNotifier, HealthOverview>(
  () {
    return HealthNotifier();
  },
);

/// Loads and refreshes health information from active Arr instances.
class HealthNotifier extends AsyncNotifier<HealthOverview> {
  int _generation = 0;
  final Map<String, List<HealthCheck>> _lastChecksByService = {};

  @override
  Future<HealthOverview> build() async {
    _generation++;
    ref.onDispose(() => _generation++);
    _lastChecksByService.clear();
    final movieRepo = ref.watch(movieRepositoryProvider);
    final seriesRepo = ref.watch(seriesRepositoryProvider);
    final generation = _generation;
    await Future<void>.value();
    if (generation == _generation) {
      ref.read(healthProgressProvider.notifier).state = const {};
    }
    return _fetchHealth(movieRepo, seriesRepo, generation);
  }

  Future<HealthOverview> _fetchHealth(
    MovieRepository? movieRepo,
    SeriesRepository? seriesRepo,
    int generation,
  ) async {
    final requests = <Future<_HealthSourceResult>>[];
    if (movieRepo != null) {
      requests.add(
        _fetchSource(
          service: 'Radarr',
          load: movieRepo.getHealth,
          generation: generation,
        ),
      );
    }
    if (seriesRepo != null) {
      requests.add(
        _fetchSource(
          service: 'Sonarr',
          load: seriesRepo.getHealth,
          generation: generation,
        ),
      );
    }

    final results = await Future.wait(requests);
    return HealthOverview(
      configuredSourceCount: requests.length,
      serverChecks: [for (final result in results) ...result.serverChecks],
      connectionFailures: [for (final result in results) ?result.failure],
    );
  }

  Future<_HealthSourceResult> _fetchSource({
    required String service,
    required Future<List<HealthCheck>> Function() load,
    required int generation,
  }) async {
    _setProgress(service, {HealthProgressStage.loading}, generation);
    try {
      final checks = await load();
      _setProgress(service, {HealthProgressStage.completed}, generation);
      if (generation == _generation) _lastChecksByService[service] = checks;
      return _HealthSourceResult(serverChecks: checks);
    } catch (error, stackTrace) {
      _setProgress(service, {HealthProgressStage.failed}, generation);
      if (generation == _generation) _lastChecksByService.remove(service);
      logger.error(
        '[HealthNotifier] Failed to load $service health status',
        error,
        stackTrace,
      );
      return _HealthSourceResult(
        failure: HealthConnectionFailure(
          service: service,
          operation: HealthConnectionOperation.loadStatus,
        ),
      );
    }
  }

  /// Starts new checks and then reloads the server-reported health status.
  ///
  /// Indexers and download clients reported as failing are tested first: the
  /// health check alone keeps them in backoff even after they answer again.
  Future<void> runHealthChecks() async {
    if (state.isLoading) return;
    final generation = ++_generation;
    final movieRepo = ref.read(movieRepositoryProvider);
    final seriesRepo = ref.read(seriesRepositoryProvider);

    state = const AsyncLoading<HealthOverview>().copyWithPrevious(state);
    ref.read(healthProgressProvider.notifier).state = const {};
    final requests =
        <
          Future<
            ({List<HealthCheck> checks, List<HealthConnectionFailure> failures})
          >
        >[
          if (movieRepo != null)
            _runAndReload(
              service: 'Radarr',
              generation: generation,
              load: movieRepo.getHealth,
              actions: (
                testAllIndexers: movieRepo.testAllIndexers,
                testAllDownloadClients: movieRepo.testAllDownloadClients,
                startHealthCheck: movieRepo.healthCheck,
              ),
            ),
          if (seriesRepo != null)
            _runAndReload(
              service: 'Sonarr',
              generation: generation,
              load: seriesRepo.getHealth,
              actions: (
                testAllIndexers: seriesRepo.testAllIndexers,
                testAllDownloadClients: seriesRepo.testAllDownloadClients,
                startHealthCheck: seriesRepo.healthCheck,
              ),
            ),
        ];

    final results = await Future.wait(requests);
    if (generation != _generation) return;
    state = AsyncData(
      HealthOverview(
        configuredSourceCount: results.length,
        serverChecks: [for (final result in results) ...result.checks],
        connectionFailures: [for (final result in results) ...result.failures],
      ),
    );
  }

  Future<({List<HealthCheck> checks, List<HealthConnectionFailure> failures})>
  _runAndReload({
    required String service,
    required int generation,
    required Future<List<HealthCheck>> Function() load,
    required _HealthCheckActions actions,
  }) async {
    final runFailure = await _runSource(
      service: service,
      actions: actions,
      generation: generation,
    );
    if (generation != _generation) {
      return (checks: <HealthCheck>[], failures: <HealthConnectionFailure>[]);
    }
    // Preserve the existing delay even on an ambiguous command failure:
    // the server may have accepted the command before the transport failed.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (generation != _generation) {
      return (checks: <HealthCheck>[], failures: <HealthConnectionFailure>[]);
    }
    final result = await _fetchSource(
      service: service,
      load: load,
      generation: generation,
    );
    if (runFailure != null) {
      _setProgress(service, {HealthProgressStage.failed}, generation);
    }
    return (
      checks: result.serverChecks,
      failures: [?runFailure, ?result.failure],
    );
  }

  /// Re-reads status only for a service whose previous status request failed.
  /// An ambiguous command failure is not automatically resubmitted.
  Future<void> retryHealthStatus(String service) async {
    final previous = state.valueOrNull;
    if (state.isLoading ||
        previous == null ||
        !previous.connectionFailures.any(
          (failure) =>
              failure.service == service &&
              failure.operation == HealthConnectionOperation.loadStatus,
        )) {
      return;
    }
    final load = switch (service) {
      'Radarr' => ref.read(movieRepositoryProvider)?.getHealth,
      'Sonarr' => ref.read(seriesRepositoryProvider)?.getHealth,
      _ => null,
    };
    if (load == null) return;
    final generation = ++_generation;
    state = const AsyncLoading<HealthOverview>().copyWithPrevious(state);
    ref.read(healthProgressProvider.notifier).state = const {};
    final result = await _fetchSource(
      service: service,
      load: load,
      generation: generation,
    );
    if (generation != _generation) return;
    final failures = [
      for (final failure in previous.connectionFailures)
        if (failure.service != service ||
            failure.operation != HealthConnectionOperation.loadStatus)
          failure,
      ?result.failure,
    ];
    state = AsyncData(
      HealthOverview(
        configuredSourceCount: previous.configuredSourceCount,
        serverChecks: [
          for (final name in ['Radarr', 'Sonarr'])
            ...?_lastChecksByService[name],
        ],
        connectionFailures: failures,
      ),
    );
  }

  Future<HealthConnectionFailure?> _runSource({
    required String service,
    required _HealthCheckActions actions,
    required int generation,
  }) async {
    try {
      await _retestFailingProviders(service, actions, generation);
      if (generation != _generation) return null;
      _setProgress(service, {HealthProgressStage.starting}, generation);
      await actions.startHealthCheck();
      _setProgress(service, {HealthProgressStage.waiting}, generation);
      return null;
    } catch (error, stackTrace) {
      _setProgress(service, {HealthProgressStage.failed}, generation);
      logger.warning(
        '[HealthNotifier] Failed to start $service health check',
        error,
        stackTrace,
      );
      return HealthConnectionFailure(
        service: service,
        operation: HealthConnectionOperation.runCheck,
      );
    }
  }

  Future<void> _retestFailingProviders(
    String service,
    _HealthCheckActions actions,
    int generation,
  ) async {
    final checks = _lastChecksByService[service] ?? const <HealthCheck>[];
    final stages = {
      if (checks.any((check) => check.reportsIndexerFailure))
        HealthProgressStage.indexers,
      if (checks.any((check) => check.reportsDownloadClientFailure))
        HealthProgressStage.clients,
    };
    if (stages.isNotEmpty) _setProgress(service, stages, generation);
    Future<void> test(
      HealthProgressStage stage,
      String name,
      Future<void> Function() operation,
    ) async {
      await _retest(service, name, operation);
      stages.remove(stage);
      if (stages.isNotEmpty) _setProgress(service, {...stages}, generation);
    }

    await Future.wait([
      if (stages.contains(HealthProgressStage.indexers))
        test(HealthProgressStage.indexers, 'indexers', actions.testAllIndexers),
      if (stages.contains(HealthProgressStage.clients))
        test(
          HealthProgressStage.clients,
          'download clients',
          actions.testAllDownloadClients,
        ),
    ]);
  }

  void _setProgress(
    String service,
    Set<HealthProgressStage> stages,
    int generation,
  ) {
    if (generation != _generation) return;
    final notifier = ref.read(healthProgressProvider.notifier);
    notifier.state = {...notifier.state, service: stages};
  }

  // A provider that still fails makes `testall` answer 400; the health check
  // that follows reports it, so the failure is only logged here.
  Future<void> _retest(
    String service,
    String providers,
    Future<void> Function() test,
  ) async {
    try {
      await test();
    } catch (error, stackTrace) {
      logger.warning(
        '[HealthNotifier] Testing $service $providers failed '
        '(400 means some still fail)',
        error,
        stackTrace,
      );
    }
  }
}

/// Operations that start a new health check on one Arr service.
typedef _HealthCheckActions = ({
  Future<void> Function() testAllIndexers,
  Future<void> Function() testAllDownloadClients,
  Future<void> Function() startHealthCheck,
});

class _HealthSourceResult {
  const _HealthSourceResult({this.serverChecks = const [], this.failure});

  final List<HealthCheck> serverChecks;
  final HealthConnectionFailure? failure;
}

/// Provider for fetching Radarr quality profiles.
final movieQualityProfilesProvider = FutureProvider<List<QualityProfile>>((
  ref,
) async {
  final movieRepo = ref.watch(movieRepositoryProvider);
  if (movieRepo == null) return [];
  return movieRepo.getQualityProfiles();
});

/// Provider for fetching Sonarr quality profiles.
final seriesQualityProfilesProvider = FutureProvider<List<QualityProfile>>((
  ref,
) async {
  final seriesRepo = ref.watch(seriesRepositoryProvider);
  if (seriesRepo == null) return [];
  return seriesRepo.getQualityProfiles();
});

/// Provider that streams internal application logs.
final appLogsProvider = StreamProvider<List<AppLogEntry>>((ref) async* {
  yield logger.logs;
  yield* logger.logStream;
});
