import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';
import '../network/api_error.dart';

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

  /// Creates a target from the operations of one service.
  const JellyfinImportTarget({
    required Future<List<T>> Function() loadCatalog,
    required Future<List<T>> Function(String term) lookup,
    required Set<ExternalId> Function(T media) idsOf,
    required bool Function(T media) isInCatalog,
    required Future<void> Function(T media, JellyfinImportOptions options)
    submit,
  }) : _loadCatalog = loadCatalog,
       _lookup = lookup,
       _idsOf = idsOf,
       _isInCatalog = isInCatalog,
       _submit = submit;

  /// Loads the external ids of every title in the catalog.
  Future<Set<ExternalId>> loadCatalogIds() async {
    final catalog = await _loadCatalog();
    return catalog.expand(_idsOf).toSet();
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
JellyfinImportTarget<Movie> radarrImportTarget(MovieRepository repository) {
  return JellyfinImportTarget<Movie>(
    loadCatalog: repository.getMovies,
    lookup: repository.lookupMovie,
    idsOf: _movieIds,
    isInCatalog: (movie) => movie.exists,
    submit: (movie, options) =>
        repository.addMovie(_movieToAdd(movie, options)),
  );
}

/// Creates the target that adds series through [repository].
JellyfinImportTarget<Series> sonarrImportTarget(SeriesRepository repository) {
  return JellyfinImportTarget<Series>(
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
