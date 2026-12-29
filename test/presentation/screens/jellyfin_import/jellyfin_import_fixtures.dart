import 'dart:async';

import 'package:arrmate/core/services/jellyfin_import_target.dart';
import 'package:arrmate/data/api/jellyfin_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/providers/jellyfin_import_provider.dart';
import 'package:arrmate/presentation/screens/movies/providers/movies_provider.dart';
import 'package:arrmate/presentation/screens/series/providers/series_provider.dart';
import 'package:arrmate/presentation/shared/providers/formatted_options_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Import options used by the tests that do not care about them.
const testImportOptions = JellyfinImportOptions(
  qualityProfileId: 1,
  rootFolderPath: '/library',
);

/// One Radarr, one Sonarr and one Jellyfin instance.
final testImportInstances = [
  for (final type in [
    InstanceType.radarr,
    InstanceType.sonarr,
    InstanceType.jellyfin,
  ])
    testImportInstance(type.name, type),
];

/// Creates an instance of [type].
Instance testImportInstance(String id, InstanceType type) =>
    Instance(id: id, type: type, label: 'My ${type.label}');

/// Creates a Jellyfin item that only has a TMDB id.
JellyfinItem testImportItem(int tmdbId) => JellyfinItem(
  id: 'item-$tmdbId',
  name: 'Title $tmdbId',
  productionYear: 2000,
  providerIds: {'tmdb': '$tmdbId'},
);

/// Instances kept in memory, already loaded.
class FakeInstancesNotifier extends InstancesNotifier {
  final List<Instance> _instances;

  /// Creates a notifier that holds [_instances].
  FakeInstancesNotifier(this._instances);

  @override
  InstancesState build() =>
      InstancesState(instances: _instances, isLoading: false);

  @override
  Future<void> selectInstance(InstanceType type, String id) async {
    state = state.copyWith(selectedInstanceIds: {type: id});
  }

  /// Removes the instance with [id], as the settings do.
  void remove(String id) {
    state = state.copyWith(
      instances: state.instances
          .where((instance) => instance.id != id)
          .toList(),
    );
  }
}

/// Jellyfin library that answers from [library] and records the requests.
class FakeJellyfin implements JellyfinService {
  /// Every item of the library, of any type.
  List<JellyfinItem> library;

  /// Largest page the fake returns, whatever the caller asks for.
  int pageSize;

  /// Start index that is answered once with no items.
  int? emptyAt;

  /// Start index whose request fails once.
  int? failsAt;

  /// Episode listings used for file-linking tests.
  List<JellyfinItem> episodes = [];
  List<String> importLibraryRoots = [];
  int rootRequests = 0;
  Completer<List<String>>? rootResponse;

  @override
  Future<List<String>> getImportLibraryRoots() async {
    rootRequests++;
    return rootResponse == null
        ? importLibraryRoots
        : await rootResponse!.future;
  }

  @override
  Future<List<JellyfinItem>> getImportEpisodes(String seriesId) async =>
      episodes;

  /// Start index of every request.
  final List<int> requestedIndexes = [];

  /// Creates the library.
  FakeJellyfin(this.library, {this.pageSize = 2, this.failsAt, this.emptyAt});

  @override
  Instance get instance => testImportInstances.last;

  @override
  Future<JellyfinItemPage> getLibraryPage({
    required String itemType,
    required int startIndex,
    required int limit,
  }) async {
    requestedIndexes.add(startIndex);
    if (failsAt == startIndex) {
      failsAt = null;
      throw StateError('jellyfin is down');
    }
    if (emptyAt == startIndex) {
      emptyAt = null;
      return JellyfinItemPage(items: const [], totalCount: library.length);
    }
    return JellyfinItemPage(
      items: library.skip(startIndex).take(pageSize).toList(),
      totalCount: library.length,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Catalog that records what is added, keyed by TMDB id.
class FakeCatalog {
  /// TMDB ids of the titles already in the catalog.
  final Set<int> tmdbIds;

  /// TMDB ids whose addition fails, with the error to throw.
  final Map<int, Object> failures = {};

  /// TMDB ids sent to the catalog, in order.
  final List<int> sentIds = [];

  /// Options of every item sent.
  final List<JellyfinImportOptions> sentOptions = [];

  /// Awaited before each addition ends.
  Future<void> Function()? beforeAdd;

  /// Creates the catalog.
  FakeCatalog([Set<int>? tmdbIds]) : tmdbIds = tmdbIds ?? {};

  /// Import target backed by this catalog.
  JellyfinImportTarget<int> get target => _target;

  late final _target = JellyfinImportTarget<int>(
    loadCatalog: () async => tmdbIds.toList(),
    lookup: (term) async => [int.parse(term.split(':').last)],
    idsOf: (id) => {ExternalId.tryParse(ExternalIdProvider.tmdb, id)!},
    isInCatalog: tmdbIds.contains,
    submit: _add,
  );

  Future<void> _add(int id, JellyfinImportOptions options) async {
    sentIds.add(id);
    sentOptions.add(options);
    await beforeAdd?.call();
    final failure = failures[id];
    if (failure != null) throw failure;
    tmdbIds.add(id);
  }
}

class _FakeMoviesNotifier extends MoviesNotifier {
  final void Function() onBuild;

  _FakeMoviesNotifier(this.onBuild);

  @override
  Future<List<Movie>> build() async {
    onBuild();
    return const [];
  }
}

class _FakeSeriesNotifier extends SeriesNotifier {
  final void Function() onBuild;

  _FakeSeriesNotifier(this.onBuild);

  @override
  Future<List<Series>> build() async {
    onBuild();
    return const [];
  }
}

/// Overrides that connect the import to [jellyfin] and [catalog].
///
/// [otherCatalogs] holds the catalogs of further instances, by instance id.
List<Override> importOverrides({
  required FakeJellyfin jellyfin,
  required FakeCatalog catalog,
  Map<String, FakeCatalog> otherCatalogs = const {},
  List<Instance>? instances,
  void Function()? onLibraryLoad,
  void Function()? onProfilesLoad,
  List<RootFolder> Function()? loadFolders,
  List<QualityProfile> Function()? loadProfiles,
}) {
  final profiles = [
    const QualityProfile(id: 1, name: 'HD-1080p'),
    const QualityProfile(id: 2, name: 'Ultra-HD with a very long profile name'),
  ];
  final folders = [
    const RootFolder(id: 1, path: '/library'),
    const RootFolder(
      id: 2,
      path: '/mnt/storage/very/long/path/that/does/not/fit/on/a/phone/screen',
    ),
  ];
  return [
    instancesProvider.overrideWith(
      () => FakeInstancesNotifier(instances ?? testImportInstances),
    ),
    jellyfinImportServiceProvider.overrideWith((ref, instance) => jellyfin),
    jellyfinImportTargetProvider.overrideWith(
      (ref, instance) => (otherCatalogs[instance.id] ?? catalog).target,
    ),
    moviesProvider.overrideWith(
      () => _FakeMoviesNotifier(onLibraryLoad ?? () {}),
    ),
    seriesProvider.overrideWith(
      () => _FakeSeriesNotifier(onLibraryLoad ?? () {}),
    ),
    movieQualityProfilesProvider.overrideWith((ref) {
      ref.watch(currentRadarrInstanceProvider);
      onProfilesLoad?.call();
      return loadProfiles?.call() ?? profiles;
    }),
    seriesQualityProfilesProvider.overrideWith((ref) {
      ref.watch(currentSonarrInstanceProvider);
      onProfilesLoad?.call();
      return loadProfiles?.call() ?? profiles;
    }),
    movieRootFoldersProvider.overrideWith(
      (ref) => loadFolders?.call() ?? folders,
    ),
    seriesRootFoldersProvider.overrideWith(
      (ref) => loadFolders?.call() ?? folders,
    ),
  ];
}
