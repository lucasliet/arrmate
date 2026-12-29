import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error.dart';
import '../../core/services/logger_service.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';
import 'data_providers.dart';
import 'instances_provider.dart';
import 'jellyfin_session_state_provider.dart';

/// Each section is loaded independently and shared by the aggregate and UI.
final instanceStatusSectionProvider = FutureProvider.autoDispose
    .family<InstanceOverviewSectionResult<InstanceStatus>, Instance>((
      ref,
      instance,
    ) {
      final repository = ref.watch(instanceRepositoryProvider);
      return _loadSection(
        instance: instance,
        section: InstanceOverviewSection.status,
        message: 'Version information is unavailable.',
        operation: () => repository.getSystemStatus(instance),
      );
    });

/// Loads disk space for a single configured Arr instance.
final instanceDiskSectionProvider = FutureProvider.autoDispose
    .family<InstanceOverviewSectionResult<List<InstanceDiskSpace>>, Instance>((
      ref,
      instance,
    ) {
      final repository = ref.watch(instanceRepositoryProvider);
      return _loadSection(
        instance: instance,
        section: InstanceOverviewSection.diskSpace,
        message: 'Disk space information is unavailable.',
        operation: () => repository.getDiskSpace(instance),
      );
    });

/// Loads media library statistics for one configured Arr instance.
final instanceLibrarySectionProvider = FutureProvider.autoDispose
    .family<InstanceOverviewSectionResult<InstanceLibraryStatistics>, Instance>(
      (ref, instance) {
        final movieRepository = instance.type == InstanceType.radarr
            ? ref.watch(movieRepositoryForInstanceProvider(instance))
            : null;
        final seriesRepository = instance.type == InstanceType.sonarr
            ? ref.watch(seriesRepositoryForInstanceProvider(instance))
            : null;
        return _loadSection(
          instance: instance,
          section: InstanceOverviewSection.library,
          message: 'Library statistics are unavailable.',
          operation: () => _loadLibraryStatistics(
            instance,
            movieRepository,
            seriesRepository,
          ),
        );
      },
    );

/// Independently resolved card content and sections still loading.
class InstanceOverviewProgress {
  /// Combines the available overview with the sections still loading.
  const InstanceOverviewProgress(this.overview, this.pending);

  /// The available data and failures for this instance.
  final InstanceStorageOverview overview;

  /// The sections whose latest requests have not completed.
  final Set<InstanceOverviewSection> pending;
}

/// Exposes partial data as individual requests complete.
final instanceOverviewProgressProvider = Provider.autoDispose
    .family<InstanceOverviewProgress, Instance>((ref, instance) {
      final status = ref.watch(instanceStatusSectionProvider(instance));
      final disk = ref.watch(instanceDiskSectionProvider(instance));
      final library = ref.watch(instanceLibrarySectionProvider(instance));
      return InstanceOverviewProgress(
        InstanceStorageOverview(
          instance: instance,
          status: status.valueOrNull?.value,
          library: library.valueOrNull?.value,
          diskSpaces: disk.valueOrNull?.value,
          failures: [
            status.valueOrNull?.failure,
            library.valueOrNull?.failure,
            disk.valueOrNull?.failure,
          ].nonNulls.toList(),
        ),
        {
          if (status.isLoading) InstanceOverviewSection.status,
          if (library.isLoading) InstanceOverviewSection.library,
          if (disk.isLoading) InstanceOverviewSection.diskSpace,
        },
      );
    });

/// Loads all independently recoverable sections for one instance.
final instanceStorageOverviewProvider = FutureProvider.autoDispose
    .family<InstanceStorageOverview, Instance>((ref, instance) async {
      final statusFuture = ref.watch(
        instanceStatusSectionProvider(instance).future,
      );
      final diskFuture = ref.watch(
        instanceDiskSectionProvider(instance).future,
      );
      final libraryFuture = ref.watch(
        instanceLibrarySectionProvider(instance).future,
      );
      final status = await statusFuture;
      final disk = await diskFuture;
      final library = await libraryFuture;
      return InstanceStorageOverview(
        instance: instance,
        status: status.value,
        library: library.value,
        diskSpaces: disk.value,
        failures: [
          status.failure,
          library.failure,
          disk.failure,
        ].nonNulls.toList(),
      );
    });

/// Loads storage overviews for every configured Radarr and Sonarr instance.
final instanceStorageOverviewsProvider =
    FutureProvider.autoDispose<List<InstanceStorageOverview>>((ref) async {
      final instances = [
        ...ref.watch(instancesByTypeProvider(InstanceType.radarr)),
        ...ref.watch(instancesByTypeProvider(InstanceType.sonarr)),
      ];
      final overviewFutures = instances.map(
        (instance) =>
            ref.watch(instanceStorageOverviewProvider(instance).future),
      );
      return Future.wait(overviewFutures);
    });

/// Checks the stored session of every Jellyfin instance against its server.
///
/// A server that accepts the session clears any expired flag, while a server
/// that rejects it with "session has expired" flags the instance. Any other
/// failure, such as an offline or slow server, is logged and leaves the flag
/// untouched, so an unreachable server never marks a session as expired.
/// Instances without a user session (API key) are skipped.
final jellyfinSessionStatusProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  final instances = ref
      .watch(instancesByTypeProvider(InstanceType.jellyfin))
      .where((instance) => instance.userSession != null)
      .toList();
  if (instances.isEmpty) return;

  final instanceRepository = ref.watch(instanceRepositoryProvider);
  final expiredNotifier = ref.read(jellyfinSessionExpiredProvider.notifier);
  await Future.wait(
    instances.map((instance) async {
      try {
        await Future.sync(() => instanceRepository.getSystemStatus(instance));
        expiredNotifier.clear(instance.id);
      } on UnauthorizedError catch (error, stackTrace) {
        if (error.message.contains('session has expired')) {
          expiredNotifier.markExpired(instance.id);
        } else {
          logger.warning(
            '[JellyfinSessionStatus] Session check failed for instance '
            '${instance.id}',
            error,
            stackTrace,
          );
        }
      } catch (error, stackTrace) {
        logger.warning(
          '[JellyfinSessionStatus] Session check failed for instance '
          '${instance.id}',
          error,
          stackTrace,
        );
      }
    }),
  );
});

Future<InstanceLibraryStatistics> _loadLibraryStatistics(
  Instance instance,
  MovieRepository? movieRepository,
  SeriesRepository? seriesRepository,
) async {
  return switch (instance.type) {
    InstanceType.radarr => InstanceLibraryStatistics.fromMovies(
      await movieRepository!.getMovies(),
    ),
    InstanceType.sonarr => InstanceLibraryStatistics.fromSeries(
      await seriesRepository!.getSeries(),
    ),
    // Design decision: Throw UnsupportedError instead of returning empty data
    // so the section loader reports the section as unavailable, mirroring
    // qBittorrent. Jellyfin overviews are never requested upstream, but the
    // switch must stay exhaustive over the instance types.
    InstanceType.qbittorrent || InstanceType.jellyfin => throw UnsupportedError(
      'Library statistics are not available for ${instance.type.label} instances',
    ),
  };
}

Future<InstanceOverviewSectionResult<T>> _loadSection<T>({
  required Instance instance,
  required InstanceOverviewSection section,
  required String message,
  required Future<T> Function() operation,
}) async {
  try {
    return InstanceOverviewSectionResult(value: await operation());
  } catch (error, stackTrace) {
    logger.error(
      '[InstanceStorageProvider] Failed to load ${section.name} for instance ${instance.id}',
      error,
      stackTrace,
    );
    final failureMessage = error is UnauthorizedError ? error.message : message;
    return InstanceOverviewSectionResult(
      failure: InstanceOverviewFailure(
        section: section,
        message: failureMessage,
      ),
    );
  }
}

/// The successful data or failure of one independently loaded section.
class InstanceOverviewSectionResult<T> {
  /// The section data, when the request succeeded.
  final T? value;

  /// The section failure, when the request failed.
  final InstanceOverviewFailure? failure;

  /// Creates a result containing the data or the failure.
  const InstanceOverviewSectionResult({this.value, this.failure});
}
