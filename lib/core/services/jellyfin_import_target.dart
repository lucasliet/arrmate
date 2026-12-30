import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';
import '../network/api_error.dart';
import '../../data/api/radarr_api.dart';
import '../../data/api/sonarr_api.dart';
import '../utils/jellyfin_import_paths.dart';
import 'logger_service.dart';

/// Tracks only confirmed additions in a single import run, including retries.
class JellyfinImportSession {
  final _added = <String, ({int id, String folder})>{};
}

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
    JellyfinImportSession,
  )?
  _link;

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
      JellyfinImportSession,
    )?
    link,
  }) : _loadCatalog = loadCatalog,
       _lookup = lookup,
       _idsOf = idsOf,
       _isInCatalog = isInCatalog,
       _submit = submit,
       _link = link;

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
    JellyfinImportOptions options, {
    JellyfinImportSession? session,
  }) async {
    if (_link != null) {
      return _link(
        candidate,
        options,
        _find,
        session ?? JellyfinImportSession(),
      );
    }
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
    link: (candidate, options, find, session) => _linkMedia<Movie>(
      candidate: candidate,
      session: session,
      options: options,
      find: find,
      catalog: repository.getMovies,
      ids: _movieIds,
      path: (m) => m.path,
      label: (m) => _titleWithYear(m.title, m.year),
      id: (m) => m.guid ?? 0,
      files: repository.getMovieFiles,
      visible: api.getVisibleMediaPaths,
      add: (m, p) =>
          repository.addMovie(_movieToAdd(m, options).copyWith(path: p)),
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
    link: (candidate, options, find, session) => _linkMedia<Series>(
      candidate: candidate,
      session: session,
      options: options,
      find: find,
      catalog: repository.getSeries,
      ids: _seriesIds,
      path: (s) => s.path,
      label: (s) => _titleWithYear(s.title, s.year),
      id: (s) => s.guid ?? 0,
      files: repository.getSeriesFiles,
      visible: api.getVisibleMediaPaths,
      add: (s, p) =>
          repository.addSeries(_seriesToAdd(s, options).copyWith(path: p)),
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

String _titleWithYear(String title, int year) =>
    year > 0 ? '$title ($year)' : title;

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
  required JellyfinImportSession session,
  required JellyfinImportOptions options,
  required JellyfinImportType type,
  required Future<T> Function(List<ExternalId>) find,
  required Future<List<T>> Function() catalog,
  required Set<ExternalId> Function(T) ids,
  required String? Function(T) path,
  required String Function(T) label,
  required int Function(T) id,
  required Future<List<MediaFile>> Function(int) files,
  required Future<List<String>> Function(String) visible,
  required Future<T> Function(T, String) add,
  required Future<void> Function(int) rescan,
}) async {
  final candidates = JellyfinImportPaths.candidates(candidate, options, type);
  final mapped = JellyfinImportPaths.candidates(
    candidate,
    options,
    type,
    explicit: true,
  ).firstOrNull;
  bool matches(List<MediaFile> records, JellyfinImportPaths manifest) {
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

  String describeIds(Iterable<ExternalId> values) =>
      values.map((value) => value.label).join(', ');
  Never failConflict(String reason) {
    logger.warning(
      '[JellyfinImportTarget] Conflict for ${type.name} '
      '${describeIds(candidate.ids)}: $reason',
    );
    throw JellyfinLinkFailure.conflictingPath;
  }

  final all = await catalog();
  final same = all
      .where((item) => ids(item).any(candidate.ids.contains))
      .toList();
  if (same.length > 1) {
    failConflict(
      'multiple catalog entries share an external id '
      '(${same.map((item) => '${label(item)} [#${id(item)}]').join(', ')})',
    );
  }
  final existing = same.firstOrNull;
  bool conflict(T item) => candidate.ids.any(
    (i) => ids(item).any((j) => i.provider == j.provider && i != j),
  );
  if (existing != null && conflict(existing)) {
    failConflict(
      'catalog entry ${label(existing)} [#${id(existing)}] has conflicting '
      'external ids (${describeIds(ids(existing))})',
    );
  }
  final ownership = session._added[candidate.id];
  if (existing != null && ownership?.id != id(existing)) {
    final folder = normalizedImportPath(path(existing));
    final matching = [
      ...candidates,
      if (mapped != null &&
          !candidates.any((c) => c.normalizedFolder == mapped.normalizedFolder))
        mapped,
    ].where((c) => c.normalizedFolder == folder);
    if (matching.length == 1 &&
        matches(await files(id(existing)), matching.single)) {
      return JellyfinImportOutcome.alreadyInCatalog;
    }
    failConflict(
      'already in catalog as ${label(existing)} [#${id(existing)}] '
      'at "${path(existing) ?? ''}" with unverified path or files',
    );
  }
  final JellyfinImportPaths manifest;
  if (mapped != null) {
    final available = (await visible(
      mapped.folder,
    )).map(normalizedImportPath).toSet();
    if (!available.containsAll(mapped.files) ||
        !available.every(mapped.files.contains)) {
      throw JellyfinLinkFailure.inaccessible;
    }
    manifest = mapped;
  } else {
    var plausible = 0;
    final confirmed = <JellyfinImportPaths>[];
    for (final candidate in candidates) {
      final available = (await visible(
        candidate.folder,
      )).map(normalizedImportPath).toSet();
      if (available.containsAll(candidate.files)) {
        plausible++;
        if (available.every(candidate.files.contains)) confirmed.add(candidate);
      }
    }
    if (plausible > 1) throw JellyfinLinkFailure.invalidPath;
    if (confirmed.isEmpty) throw JellyfinLinkFailure.inaccessible;
    manifest = confirmed.single;
  }
  for (final other in all) {
    if (existing != null && id(other) == id(existing)) continue;
    final otherPath = normalizedImportPath(path(other));
    if (otherPath == manifest.normalizedFolder) {
      throw JellyfinFolderInUseException(label(other));
    }
    if (otherPath != null &&
        importPathsOverlap(otherPath, manifest.normalizedFolder)) {
      failConflict(
        'folder "${manifest.normalizedFolder}" overlaps catalog entry '
        '${label(other)} [#${id(other)}] at "$otherPath"',
      );
    }
  }
  if (existing != null) {
    final sameFolder =
        normalizedImportPath(path(existing)) == manifest.normalizedFolder;
    if (!sameFolder) {
      failConflict(
        'catalog entry ${label(existing)} [#${id(existing)}] moved from '
        '"${manifest.normalizedFolder}" to "${path(existing) ?? ''}"',
      );
    }
    final prior = await files(id(existing));
    final createdHere =
        ownership?.id == id(existing) &&
        ownership?.folder == manifest.normalizedFolder;
    if (matches(prior, manifest)) {
      return createdHere
          ? JellyfinImportOutcome.added
          : JellyfinImportOutcome.alreadyInCatalog;
    }
    // An unrelated or pre-existing title must never be modified.
    if (!createdHere) {
      failConflict(
        'catalog entry ${label(existing)} [#${id(existing)}] was not created '
        'at "${manifest.normalizedFolder}" in this run',
      );
    }
    final priorPaths = prior.map(
      (r) => normalizedImportPath(
        r.path ?? '${manifest.normalizedFolder}/${r.relativePath ?? ''}',
      ),
    );
    if (priorPaths.any((p) => !manifest.files.contains(p))) {
      failConflict(
        'catalog entry ${label(existing)} [#${id(existing)}] has linked files '
        'outside the Jellyfin manifest',
      );
    }
  } else if (ownership != null) {
    // The title created earlier in this run is no longer in the catalog.
    failConflict(
      'entry #${ownership.id} created earlier in this run is no longer in the '
      'catalog',
    );
  }
  final available = (await visible(
    manifest.folder,
  )).map(normalizedImportPath).toSet();
  if (!available.containsAll(manifest.files) ||
      available.any((file) => file == null || !manifest.files.contains(file))) {
    throw JellyfinLinkFailure.inaccessible;
  }
  final T media;
  if (existing != null) {
    media = existing;
  } else {
    final found = await find(candidate.ids);
    if (conflict(found)) {
      failConflict(
        'lookup result ${label(found)} has conflicting external ids '
        '(${describeIds(ids(found))})',
      );
    }
    if (id(found) > 0) {
      failConflict(
        'lookup result ${label(found)} already exists in catalog with id '
        '#${id(found)}',
      );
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
  session._added[candidate.id] = (
    id: id(media),
    folder: manifest.normalizedFolder,
  );
  await rescan(id(media));
  for (var attempt = 0; attempt < 12; attempt++) {
    if (matches(await files(id(media)), manifest)) {
      return JellyfinImportOutcome.added;
    }
    if (attempt != 11) await Future<void>.delayed(const Duration(seconds: 2));
  }
  throw JellyfinLinkFailure.unverified;
}
