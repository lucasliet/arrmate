import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/api_error.dart';
import '../../../../core/services/jellyfin_import_target.dart';
import '../../../../core/services/jellyfin_root_mapping_store.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../core/services/media_add_defaults_store.dart';
import '../../../../core/utils/jellyfin_import_classifier.dart';
import '../../../../core/utils/jellyfin_import_paths.dart';
import '../../../../data/api/jellyfin_service.dart';
import '../../../../domain/models/models.dart';
import '../../../providers/data_providers.dart';
import '../../../providers/instances_provider.dart';
import '../../../providers/jellyfin_session_state_provider.dart';
import '../../movies/providers/movies_provider.dart';
import '../../series/providers/series_provider.dart';
import 'jellyfin_import_state.dart';

/// Number of library items requested from Jellyfin at a time.
const int jellyfinImportPageSize = 200;

/// Provider for the Jellyfin client the import reads the library with.
final jellyfinImportServiceProvider = Provider.autoDispose
    .family<JellyfinService, Instance>((ref, instance) {
      return JellyfinService(instance);
    });

/// Provider for a Radarr or Sonarr [Instance] as an import target.
final jellyfinImportTargetProvider = Provider.autoDispose
    .family<JellyfinImportTarget<Object>, Instance>((ref, instance) {
      return instance.type == InstanceType.radarr
          ? radarrImportTarget(
              ref.watch(movieRepositoryForInstanceProvider(instance)),
              api: ref.watch(radarrApiForInstanceProvider(instance)),
            )
          : sonarrImportTarget(
              ref.watch(seriesRepositoryForInstanceProvider(instance)),
              api: ref.watch(sonarrApiForInstanceProvider(instance)),
            );
    });

/// Quality profile and root folder last used when adding by hand.
///
/// The monitoring choice is left out on purpose: an import always starts
/// unmonitored.
final jellyfinImportDefaultsProvider = FutureProvider.autoDispose
    .family<
      ({int? qualityProfileId, String? rootFolderPath}),
      JellyfinImportType
    >((ref, type) async {
      final instanceId = ref.watch(
        currentInstanceProvider(type.target).select((instance) => instance?.id),
      );
      if (instanceId == null) {
        return (qualityProfileId: null, rootFolderPath: null);
      }
      final store = MediaAddDefaultsStore();
      switch (type) {
        case JellyfinImportType.movie:
          final defaults = await store.loadMovie(instanceId);
          return (
            qualityProfileId: defaults.qualityProfileId,
            rootFolderPath: defaults.rootFolderPath,
          );
        case JellyfinImportType.series:
          final defaults = await store.loadSeries(instanceId);
          return (
            qualityProfileId: defaults.qualityProfileId,
            rootFolderPath: defaults.rootFolderPath,
          );
      }
    });

/// Whether [error] reports that Jellyfin rejected the stored session, as
/// opposed to refusing one request.
bool isJellyfinSessionExpired(Object error) =>
    error is UnauthorizedError && error.message.contains('session has expired');

/// Provider that finds and imports the Jellyfin items missing from a catalog.
final jellyfinImportProvider = NotifierProvider.autoDispose
    .family<JellyfinImportNotifier, JellyfinImportState, JellyfinImportType>(
      JellyfinImportNotifier.new,
    );

/// Reads the Jellyfin library and sends the chosen items one at a time.
///
/// Selecting another Jellyfin, Radarr or Sonarr instance starts over, except
/// during an import: that one ends on the instance it started with, and the
/// new instance is read once its summary is closed. Reading that began before
/// a restart is recognized by its generation and dropped.
class JellyfinImportNotifier
    extends AutoDisposeFamilyNotifier<JellyfinImportState, JellyfinImportType> {
  int _generation = 0;
  JellyfinImportClassifier? _classifier;
  JellyfinImportSession? _importSession;
  KeepAliveLink? _runKeepAlive;
  bool _restartsAfterRun = false;

  @override
  JellyfinImportState build(JellyfinImportType arg) {
    ref.onDispose(() => _generation++);
    ref.onCancel(() {
      // Leaving an already completed summary is equivalent to closing it.
      // Keep an active import alive, including its result if it finishes while
      // away, so returning to an in-flight import never loses the outcome.
      if (_runKeepAlive != null && state.run?.isRunning == false) {
        _runKeepAlive?.close();
        _runKeepAlive = null;
      }
    });
    _classifier = null;
    _importSession = null;
    _runKeepAlive = null;
    _restartsAfterRun = false;
    final jellyfinId = _followInstance(InstanceType.jellyfin);
    final targetId = _followInstance(arg.target);
    if (jellyfinId == null || targetId == null) {
      return const JellyfinImportState();
    }
    final generation = _generation;
    scheduleMicrotask(() {
      if (generation == _generation) unawaited(scan());
    });
    return const JellyfinImportState(isScanning: true);
  }

  String? _followInstance(InstanceType type) {
    final selectedId = currentInstanceProvider(
      type,
    ).select((instance) => instance?.id);
    ref.listen(selectedId, (_, _) => _restart());
    return ref.read(selectedId);
  }

  void _restart() {
    if (state.run != null) {
      _restartsAfterRun = true;
      return;
    }
    ref.invalidateSelf();
  }

  /// Reads the library page by page, going on from where it stopped when an
  /// error interrupted it.
  ///
  /// An empty page before the end of the library is an error too, so a partial
  /// reading never passes for a complete one.
  Future<void> scan() async {
    final generation = _generation;
    final instance = ref.read(currentJellyfinInstanceProvider);
    final targetInstance = ref.read(currentInstanceProvider(arg.target));
    if (instance == null || targetInstance == null) return;
    final target = ref.read(jellyfinImportTargetProvider(targetInstance));
    state = state.copyWith(isScanning: true, scanError: () => null);
    final service = ref.read(jellyfinImportServiceProvider(instance));
    try {
      final classifier = _classifier ?? await _createClassifier(target);
      if (generation != _generation) return;
      _classifier = classifier;
      var hasMore = true;
      while (hasMore) {
        final page = await _loadPage(service);
        if (generation != _generation) return;
        _append(page, classifier);
        hasMore = state.scannedCount < state.totalCount;
        if (hasMore && page.items.isEmpty) {
          throw const UnexpectedResponseError();
        }
      }
      state = state.copyWith(isScanning: false);
    } catch (error, stackTrace) {
      if (generation != _generation) return;
      logger.error(
        '[JellyfinImportNotifier] Reading the ${arg.name} library failed',
        error,
        stackTrace,
      );
      state = state.copyWith(isScanning: false, scanError: () => error);
    }
  }

  Future<JellyfinImportClassifier> _createClassifier(
    JellyfinImportTarget<Object> target,
  ) async {
    final catalog = await target.loadCatalogIds();
    return JellyfinImportClassifier(type: arg, catalogIds: catalog);
  }

  Future<JellyfinItemPage> _loadPage(JellyfinService service) async {
    final expiredSessions = ref.read(jellyfinSessionExpiredProvider.notifier);
    try {
      return await service.getLibraryPage(
        itemType: arg.jellyfinItemType,
        startIndex: state.scannedCount,
        limit: jellyfinImportPageSize,
      );
    } on UnauthorizedError catch (error) {
      if (isJellyfinSessionExpired(error)) {
        expiredSessions.markExpired(service.instance.id);
      }
      rethrow;
    }
  }

  void _append(JellyfinItemPage page, JellyfinImportClassifier classifier) {
    final batch = classifier.classify(page.items);
    state = state.copyWith(
      scannedCount: state.scannedCount + page.items.length,
      totalCount: page.totalCount,
      candidates: [...state.candidates, ...batch.candidates],
      excluded: [...state.excluded, ...batch.excluded],
      existingCount: state.existingCount + batch.existingCount,
    );
  }

  /// Selects or unselects the candidate with [id].
  void toggle(String id) {
    final selectedIds = {...state.selectedIds};
    if (!selectedIds.remove(id)) selectedIds.add(id);
    state = state.copyWith(selectedIds: selectedIds);
  }

  /// Selects every candidate, or none when [selected] is false.
  void selectAll(bool selected) {
    state = state.copyWith(
      selectedIds: {
        if (selected)
          for (final candidate in state.candidates) candidate.id,
      },
    );
  }

  /// Imports the selected candidates with [options], in the Jellyfin order.
  Future<void> start(JellyfinImportOptions options) async {
    final items = state.candidates
        .where((candidate) => state.selectedIds.contains(candidate.id))
        .toList();
    if (items.isEmpty || !state.isScanComplete || state.run != null) return;
    final source = ref.read(currentJellyfinInstanceProvider);
    final target = ref.read(currentInstanceProvider(arg.target));
    if (source == null || target == null) return;
    _runKeepAlive = ref.keepAlive();
    _importSession = JellyfinImportSession();
    state = state.copyWith(
      run: () => JellyfinImportRun(
        source: source,
        target: target,
        options: options,
        items: items,
      ),
    );
    await _send(items, target);
  }

  /// Sends the failed items again, to the instance and with the options of the
  /// import.
  ///
  /// Does nothing when that instance is no longer configured.
  Future<void> retryFailed() async {
    final run = state.run;
    if (run == null || run.isRunning) return;
    final failedItems = run.failedItems;
    final target = ref
        .read(instancesByTypeProvider(arg.target))
        .where((instance) => instance.id == run.target.id)
        .firstOrNull;
    if (failedItems.isEmpty || target == null) return;
    state = state.copyWith(run: run.retrying);
    await _send(failedItems, target);
  }

  /// Closes the summary and returns to the items that are still missing.
  ///
  /// Items that failed stay selected, unless another instance was selected
  /// meanwhile, which starts over.
  void finish() {
    final run = state.run;
    if (run == null || run.isRunning) return;
    final failedIds = {for (final item in run.failedItems) item.id};
    final doneIds = run.results.keys.toSet().difference(failedIds);
    state = state.copyWith(
      candidates: state.candidates
          .where((candidate) => !doneIds.contains(candidate.id))
          .toList(),
      existingCount: state.existingCount + doneIds.length,
      selectedIds: failedIds,
      run: () => null,
    );
    _importSession = null;
    _runKeepAlive?.close();
    _runKeepAlive = null;
    if (_restartsAfterRun) ref.invalidateSelf();
  }

  Future<void> _send(
    List<JellyfinImportCandidate> items,
    Instance instance,
  ) async {
    final generation = _generation;
    final run = state.run!;
    final target = ref.read(jellyfinImportTargetProvider(instance));
    JellyfinRootMapping? mapping;
    try {
      mapping = await const JellyfinRootMappingStore().load(
        run.source.id,
        run.target.id,
        run.options.rootFolderPath,
      );
    } catch (error, stackTrace) {
      logger.warning(
        '[JellyfinImportNotifier] Could not load Jellyfin root mapping for '
        'source=${run.source.id} target=${run.target.id} '
        'root="${run.options.rootFolderPath}"',
        error,
        stackTrace,
      );
      if (generation != _generation) return;
      for (final item in items) {
        _updateRun(
          (run) => run.withResult(
            item.id,
            const JellyfinImportResult.failure(
              JellyfinLinkFailure.mappingUnavailable,
            ),
          ),
        );
      }
      _updateRun((run) => run.finished());
      return;
    }
    if (generation != _generation) return;
    final options = run.options.withRootMapping(mapping);
    for (final item in items) {
      final result = await _sendItem(target, item, options);
      if (generation != _generation) return;
      _updateRun((run) => run.withResult(item.id, result));
    }
    _updateRun((run) => run.finished());
    _reloadLibrary();
  }

  Future<JellyfinImportResult> _sendItem(
    JellyfinImportTarget<Object> target,
    JellyfinImportCandidate item,
    JellyfinImportOptions options,
  ) async {
    try {
      if (arg == JellyfinImportType.series && item.item.path != null) {
        final service = ref.read(
          jellyfinImportServiceProvider(state.run!.source),
        );
        final episodes = await service.getImportEpisodes(item.id);
        final paths = <String>[];
        final episodeFiles = <(int, int), String>{};
        for (final episode in episodes) {
          final path = singleImportMediaPath(episode);
          final season = episode.parentIndexNumber;
          final number = episode.indexNumber;
          if (season != null && number != null) {
            final previous = episodeFiles.putIfAbsent((
              season,
              number,
            ), () => path);
            if (previous != path) {
              final epLabel =
                  'S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}';
              logger.warning(
                '[JellyfinImportNotifier] Multiple versions for $epLabel in '
                'series "${item.item.name ?? item.id}" (${item.ids.first.label}): '
                '"$previous" vs "$path"',
              );
              throw JellyfinLinkFailure.multipleVersions;
            }
          }
          paths.add(path);
        }
        item = JellyfinImportCandidate(
          item: item.item,
          ids: item.ids,
          episodePaths: paths,
        );
      }
      return JellyfinImportResult.success(
        await target.add(item, options, session: _importSession),
      );
    } catch (error, stackTrace) {
      final title = item.item.name;
      final label = title == null || title.isEmpty
          ? '${item.ids.first.label} (jellyfinId=${item.id})'
          : '"$title" (${item.ids.first.label}, jellyfinId=${item.id})';
      logger.warning(
        '[JellyfinImportNotifier] Could not import ${arg.name} $label',
        error,
        stackTrace,
      );
      return JellyfinImportResult.failure(error);
    }
  }

  void _updateRun(JellyfinImportRun Function(JellyfinImportRun run) update) {
    final run = state.run;
    if (run == null) return;
    state = state.copyWith(run: () => update(run));
  }

  void _reloadLibrary() {
    final run = state.run;
    if (run == null) return;
    // Even a failed verification can follow a successful catalog write.
    ref.invalidate(
      arg == JellyfinImportType.movie ? moviesProvider : seriesProvider,
    );
  }
}
