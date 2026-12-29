import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';
import '../network/api_error.dart';
import '../../data/api/radarr_api.dart';
import '../../data/api/sonarr_api.dart';
import '../utils/jellyfin_import_paths.dart';

/// Adds Jellyfin items to a Radarr or Sonarr catalog by external id.
///
/// The flow is the same for movies and series. [T] is the catalog model, and
/// the callbacks hold what differs between the two services.
class JellyfinImportTarget<T> {
  final Future<List<T>> Function() _loadCatalog;
  final Future<List<T>> Function(String term) _lookup;
  final Set<ExternalId> Function(T media) _idsOf;
  final bool Function(T media) _isInCatalog;
  final Future<void> Function(T media, JellyfinImportOptions options) _submit;

  final Future<JellyfinImportOutcome> Function(
    JellyfinImportCandidate,
    JellyfinImportOptions,
    Future<T> Function(List<ExternalId>),
  )?
  _link;
  final bool Function(T)? _isLinked;

  /// Creates a target from the operations of one service.
  const JellyfinImportTarget({
    required Future<List<T>> Function() loadCatalog,
    required Future<List<T>> Function(String term) lookup,
    required Set<ExternalId> Function(T media) idsOf,
    required bool Function(T media) isInCatalog,
    required Future<void> Function(T media, JellyfinImportOptions options)
    submit,
    Future<JellyfinImportOutcome> Function(
      JellyfinImportCandidate,
      JellyfinImportOptions,
      Future<T> Function(List<ExternalId>),
    )?
    link,
    bool Function(T)? isLinked,
  }) : _loadCatalog = loadCatalog,
       _lookup = lookup,
       _idsOf = idsOf,
       _isInCatalog = isInCatalog,
       _submit = submit,
       _link = link,
       _isLinked = isLinked;

  /// Loads the external ids of every title in the catalog.
  Future<Set<ExternalId>> loadCatalogIds() async {
    final catalog = await _loadCatalog();
    return catalog
        .where((item) => _isLinked?.call(item) ?? true)
        .expand(_idsOf)
        .toSet();
  }

  /// Separates titles already linked from titles eligible for explicit repair.
  Future<({Set<ExternalId> linked, Set<ExternalId> repairable})>
  classifyCatalog() async {
    final catalog = await _loadCatalog();
    final linked = <ExternalId>{};
    final repairable = <ExternalId>{};
    for (final item in catalog) {
      (_isLinked?.call(item) ?? true ? linked : repairable).addAll(
        _idsOf(item),
      );
    }
    return (linked: linked, repairable: repairable);
  }

  /// Adds [candidate] with [options].
  ///
  /// Sends nothing when the catalog already has the title, which also covers
  /// an earlier attempt that timed out after the server had added it. Throws a
  /// [JellyfinImportNotFoundException] when no id finds the title. The server
  /// refusing the lookup of one id does not stop the others from being tried.
  Future<JellyfinImportOutcome> add(
    JellyfinImportCandidate candidate,
    JellyfinImportOptions options,
  ) async {
    if (_link != null) return _link(candidate, options, _find);
    final media = await _find(candidate.ids);
    if (_isInCatalog(media)) return JellyfinImportOutcome.alreadyInCatalog;
    await _submit(media, options);
    return JellyfinImportOutcome.added;
  }

  Future<T> _find(List<ExternalId> ids) async {
    ServerError? lookupError;
    for (final id in ids) {
      try {
        final match = await _findById(id);
        if (match != null) return match;
      } on ServerError catch (error) {
        lookupError ??= error;
      }
    }
    throw lookupError ?? const JellyfinImportNotFoundException();
  }

  Future<T?> _findById(ExternalId id) async {
    final results = await _lookup(id.lookupTerm);
    return results.where((media) => _idsOf(media).contains(id)).firstOrNull;
  }
}

/// Creates the target that adds movies through [repository].
JellyfinImportTarget<Movie> radarrImportTarget(
  MovieRepository repository, {
  required RadarrApi api,
}) {
  return JellyfinImportTarget<Movie>(
    isLinked: (movie) => movie.hasFile == true,
    link: (candidate, options, find) => _linkMedia<Movie>(
      candidate: candidate,
      options: options,
      find: find,
      catalog: repository.getMovies,
      ids: _movieIds,
      path: (m) => m.path,
      id: (m) => m.id,
      files: repository.getMovieFiles,
      visible: api.getVisibleMediaPaths,
      add: (m, p) =>
          repository.addMovie(_movieToAdd(m, options).copyWith(path: p)),
      update: api.updateImportPath,
      rescan: repository.rescanMovie,
      type: JellyfinImportType.movie,
    ),
    loadCatalog: repository.getMovies,
    lookup: repository.lookupMovie,
    idsOf: _movieIds,
    isInCatalog: (movie) => movie.exists,
    submit: (movie, options) =>
        repository.addMovie(_movieToAdd(movie, options)),
  );
}

/// Creates the target that adds series through [repository].
JellyfinImportTarget<Series> sonarrImportTarget(
  SeriesRepository repository, {
  required SonarrApi api,
}) {
  return JellyfinImportTarget<Series>(
    isLinked: (series) =>
        series.statistics != null &&
        (series.episodeFileCount > 0 &&
            series.episodeFileCount >= series.statistics!.totalEpisodeCount),
    link: (candidate, options, find) => _linkMedia<Series>(
      candidate: candidate,
      options: options,
      find: find,
      catalog: repository.getSeries,
      ids: _seriesIds,
      path: (s) => s.path,
      id: (s) => s.id,
      files: repository.getSeriesFiles,
      visible: api.getVisibleMediaPaths,
      add: (s, p) =>
          repository.addSeries(_seriesToAdd(s, options).copyWith(path: p)),
      update: api.updateImportPath,
      rescan: repository.rescanSeries,
      type: JellyfinImportType.series,
    ),
    loadCatalog: repository.getSeries,
    lookup: repository.lookupSeries,
    idsOf: _seriesIds,
    isInCatalog: (series) => series.exists,
    submit: (series, options) =>
        repository.addSeries(_seriesToAdd(series, options)),
  );
}

Set<ExternalId> _movieIds(Movie movie) => {
  ?ExternalId.tryParse(ExternalIdProvider.tmdb, movie.tmdbId),
  ?ExternalId.tryParse(ExternalIdProvider.imdb, movie.imdbId),
};

Set<ExternalId> _seriesIds(Series series) => {
  ?ExternalId.tryParse(ExternalIdProvider.tvdb, series.tvdbId),
  ?ExternalId.tryParse(ExternalIdProvider.imdb, series.imdbId),
  ?ExternalId.tryParse(ExternalIdProvider.tmdb, series.tmdbId),
};

Movie _movieToAdd(Movie movie, JellyfinImportOptions options) {
  return movie.copyWith(
    monitored: options.monitored,
    minimumAvailability: MovieStatus.released,
    qualityProfileId: options.qualityProfileId,
    rootFolderPath: options.rootFolderPath,
    addOptions: MovieAddOptions(
      monitor: options.monitored
          ? MovieMonitorType.movieOnly
          : MovieMonitorType.none,
    ),
    added: DateTime.now(),
  );
}

Series _seriesToAdd(Series series, JellyfinImportOptions options) {
  return series.copyWith(
    monitored: options.monitored,
    monitorNewItems: options.monitored
        ? SeriesMonitorNewItems.all
        : SeriesMonitorNewItems.none,
    seasons: options.monitored
        ? series.seasons
        : series.seasons
              .map((season) => season.copyWith(monitored: false))
              .toList(),
    qualityProfileId: options.qualityProfileId,
    rootFolderPath: options.rootFolderPath,
    seasonFolder: true,
    addOptions: SeriesAddOptions(
      monitor: options.monitored
          ? SeriesMonitorType.all
          : SeriesMonitorType.none,
    ),
    added: DateTime.now(),
  );
}

Future<JellyfinImportOutcome> _linkMedia<T>({
  required JellyfinImportCandidate candidate,
  required JellyfinImportOptions options,
  required JellyfinImportType type,
  required Future<T> Function(List<ExternalId>) find,
  required Future<List<T>> Function() catalog,
  required Set<ExternalId> Function(T) ids,
  required String? Function(T) path,
  required int Function(T) id,
  required Future<List<MediaFile>> Function(int) files,
  required Future<List<String>> Function(String) visible,
  required Future<T> Function(T, String) add,
  required Future<T> Function(T, String) update,
  required Future<void> Function(int) rescan,
}) async {
  final manifest = JellyfinImportPaths.resolve(candidate, options, type);
  bool matches(List<MediaFile> records) {
    final paths = records
        .where((r) => r.id > 0 && r.size > 0)
        .map(
          (r) => normalizedImportPath(
            r.path ?? '${manifest.normalizedFolder}/${r.relativePath ?? ''}',
          ),
        )
        .toSet();
    return paths.containsAll(manifest.files);
  }

  final all = await catalog();
  final same = all
      .where((item) => ids(item).any(candidate.ids.contains))
      .toList();
  if (same.length > 1) throw JellyfinLinkFailure.conflictingPath;
  final existing = same.firstOrNull;
  bool conflict(T item) => candidate.ids.any(
    (i) => ids(item).any((j) => i.provider == j.provider && i != j),
  );
  if (existing != null && conflict(existing)) {
    throw JellyfinLinkFailure.conflictingPath;
  }
  for (final other in all) {
    if (existing != null && id(other) == id(existing)) continue;
    final otherPath = normalizedImportPath(path(other));
    if (otherPath != null &&
        importPathsOverlap(otherPath, manifest.normalizedFolder)) {
      throw JellyfinLinkFailure.conflictingPath;
    }
  }
  if (existing != null) {
    final prior = await files(id(existing));
    if (prior.isNotEmpty) {
      if (matches(prior)) return JellyfinImportOutcome.alreadyInCatalog;
      // An interrupted scan can be retried at the same folder, but never
      // repoint a title that already has files.
      final priorPaths = prior.map(
        (r) => normalizedImportPath(
          r.path ?? '${manifest.normalizedFolder}/${r.relativePath ?? ''}',
        ),
      );
      if (normalizedImportPath(path(existing)) != manifest.normalizedFolder ||
          priorPaths.any((p) => !manifest.files.contains(p))) {
        throw JellyfinLinkFailure.conflictingPath;
      }
    }
  }
  final available = (await visible(
    manifest.folder,
  )).map(normalizedImportPath).toSet();
  if (!available.containsAll(manifest.files) ||
      available.any((file) => file != null && !manifest.files.contains(file))) {
    throw JellyfinLinkFailure.inaccessible;
  }
  final T media;
  if (existing != null) {
    if (normalizedImportPath(path(existing)) == manifest.normalizedFolder) {
      media = existing;
    } else {
      if (!candidate.repair) throw JellyfinLinkFailure.conflictingPath;
      media = await update(existing, manifest.folder);
    }
  } else {
    final found = await find(candidate.ids);
    if (conflict(found) || id(found) > 0) {
      throw JellyfinLinkFailure.conflictingPath;
    }
    media = await add(found, manifest.folder);
  }
  if (id(media) <= 0 ||
      conflict(media) ||
      !ids(media).any(candidate.ids.contains) ||
      (existing != null && id(media) != id(existing)) ||
      normalizedImportPath(path(media)) != manifest.normalizedFolder) {
    throw JellyfinLinkFailure.unverified;
  }
  await rescan(id(media));
  for (var attempt = 0; attempt < 12; attempt++) {
    if (matches(await files(id(media)))) {
      return existing == null
          ? JellyfinImportOutcome.added
          : JellyfinImportOutcome.repaired;
    }
    if (attempt != 11) await Future<void>.delayed(const Duration(seconds: 2));
  }
  throw JellyfinLinkFailure.unverified;
}
