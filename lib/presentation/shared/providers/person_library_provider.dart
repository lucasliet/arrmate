import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/platform_capabilities.dart';
import '../../../core/services/logger_service.dart';
import '../../../core/services/series_cast_store.dart';
import '../../../domain/models/models.dart';
import '../../providers/data_providers.dart';
import '../../screens/movies/providers/movies_provider.dart';
import '../../screens/series/providers/series_provider.dart';
import 'media_preview_details_provider.dart';

/// Requests sent at once while resolving the people of many titles.
const _batchSize = 6;

/// How long to wait for a series that did not answer in the default time.
const _slowSeriesTimeout = Duration(seconds: 60);

/// How long the credits of the whole Radarr library are reused.
const _creditIndexLifetime = Duration(minutes: 10);

/// Cast and crew of a movie in the library, by its Radarr id.
///
/// Radarr itself answers, so this also works in the web build. A failure is
/// logged and surfaces as an error state the details screen hides.
final libraryMovieCreditsProvider = FutureProvider.autoDispose
    .family<MediaPreviewDetails, int>((ref, movieId) async {
      final repository = ref.watch(movieRepositoryProvider);
      if (repository == null) return const MediaPreviewDetails();
      try {
        return MediaPreviewDetails.fromCredits(
          await repository.getMovieCredits(movieId),
        );
      } catch (e) {
        logger.warning(
          '[LibraryMovieCredits] Credits unavailable for movie $movieId: '
          '${e.runtimeType}',
        );
        rethrow;
      }
    });

/// Who is credited in the whole Radarr library.
///
/// The response is large, so it is reused for a few minutes unless the
/// library gains or loses movies.
final movieCreditIndexProvider = FutureProvider.autoDispose<MovieCreditIndex>((
  ref,
) async {
  final repository = ref.watch(movieRepositoryProvider);
  if (repository == null) return const MovieCreditIndex.empty();
  await ref.watch(
    moviesProvider.selectAsync(
      (movies) => (movies.map((movie) => movie.id).toList()..sort()).join(','),
    ),
  );
  final index = await repository.getCreditIndex();
  final link = ref.keepAlive();
  final timer = Timer(_creditIndexLifetime, link.close);
  ref.onDispose(timer.cancel);
  return index;
});

/// Metadata id of a movie whose alternate titles do not carry it.
///
/// Read from the movie's own credits. `null` when Radarr has none for it yet,
/// which is asked again next time since Radarr fills them in later; a known id
/// never changes, so it is kept.
final movieMetadataIdProvider = FutureProvider.autoDispose.family<int?, int>((
  ref,
  movieId,
) async {
  final repository = ref.watch(movieRepositoryProvider);
  if (repository == null) return null;
  final credits = await repository.getMovieCredits(movieId);
  final id = credits
      .map((credit) => credit.movieMetadataId)
      .nonNulls
      .firstOrNull;
  if (id != null) ref.keepAlive();
  return id;
});

/// Movies in the library a person is credited in.
///
/// To retry the [PersonMovies.uncheckedIds], invalidate their
/// [movieMetadataIdProvider].
final personMoviesProvider = FutureProvider.autoDispose
    .family<PersonMovies, PersonQuery>((ref, person) async {
      final movies = await ref.watch(moviesProvider.future);
      if (movies.isEmpty) return const PersonMovies();
      final index = await ref.watch(movieCreditIndexProvider.future);
      final credited = index.metadataIdsOf(person);
      if (credited.isEmpty) return const PersonMovies();

      final metadataIds = {
        for (final movie in movies) movie.id: ?movie.metadataId,
      };
      final unmatched = credited.difference(metadataIds.values.toSet());
      final candidates = [
        for (final movie in movies)
          if (!metadataIds.containsKey(movie.id)) movie.id,
      ];
      final unchecked = <int>[];
      for (
        var start = 0;
        start < candidates.length && unmatched.isNotEmpty;
        start += _batchSize
      ) {
        final batch = candidates.skip(start).take(_batchSize).toList();
        final failed = <int>[];
        await Future.wait(
          batch.map((movieId) async {
            try {
              final id = await ref.watch(
                movieMetadataIdProvider(movieId).future,
              );
              if (id == null) return;
              metadataIds[movieId] = id;
              unmatched.remove(id);
            } catch (e) {
              logger.warning(
                '[PersonLibrary] Could not match the credits of movie '
                '$movieId: ${e.runtimeType}',
              );
              failed.add(movieId);
            }
          }),
        );
        unchecked.addAll(failed);
        if (failed.length == batch.length) {
          // The server is unreachable; the rest would only fail one by one.
          unchecked.addAll(candidates.skip(start + batch.length));
          break;
        }
      }

      return PersonMovies(
        movies: [
          for (final movie in movies)
            if (credited.contains(metadataIds[movie.id]) &&
                movie.tmdbId != person.excludedMovieTmdbId)
              movie,
        ],
        // Without credits left to place, the failures change nothing.
        uncheckedIds: unmatched.isEmpty ? const [] : unchecked,
      );
    });

/// Provides the [SeriesCastStore] behind [seriesCastIndexProvider].
final seriesCastStoreProvider = Provider<SeriesCastStore>(
  (ref) => SeriesCastStore(),
);

String _failureReason(Object error) => error is DioException
    ? '${error.type.name} ${error.response?.statusCode ?? ''}'.trimRight()
    : '${error.runtimeType}';

bool _isReceiveTimeout(Object error) =>
    error is DioException && error.type == DioExceptionType.receiveTimeout;

/// Cast of every series in the library, growing as each one is looked up.
///
/// Sonarr exposes no cast, so the public metadata server is asked once per
/// series and the answers are kept on the device. A series that fails is asked
/// once more, with a longer timeout, after the others. Closing the last listener
/// stops the lookup; the next one resumes from what was stored. The web build
/// asks nothing: that server sends no CORS headers.
final seriesCastIndexProvider = StreamProvider.autoDispose<SeriesCastIndex>((
  ref,
) async* {
  final isWeb = ref.watch(platformCapabilitiesProvider).isWeb;
  final service = ref.watch(mediaMetadataServiceProvider);
  final store = ref.watch(seriesCastStoreProvider);
  final library = await ref.watch(seriesProvider.future);
  final ids = {
    for (final series in library)
      if (series.tvdbId > 0) series.tvdbId,
  };
  if (isWeb) {
    yield SeriesCastIndex.unsupported(total: ids.length);
    return;
  }

  final stored = await store.load();
  SeriesCastIndex snapshot({int failed = 0, bool isComplete = false}) =>
      SeriesCastIndex(
        castByTvdbId: {
          for (final id in ids)
            if (stored[id] case final cast?) id: cast.names,
        },
        total: ids.length,
        failed: failed,
        isComplete: isComplete,
      );

  final pending = ids.where((id) => !stored.containsKey(id)).toList();
  if (pending.isEmpty) {
    yield snapshot(isComplete: true);
    return;
  }

  Future<(int, Object?)> lookUp(int id, Duration? receiveTimeout) async {
    try {
      final names = await service.getSeriesCastNames(
        id,
        receiveTimeout: receiveTimeout,
      );
      stored[id] = StoredSeriesCast(
        fetchedAt: DateTime.now(),
        names: names.map(personNameKey).toSet(),
      );
      return (id, null);
    } catch (e) {
      logger.warning(
        '[SeriesCastIndex] Cast unavailable for $id: ${_failureReason(e)}',
      );
      return (id, e);
    }
  }

  final failed = <int>{};
  var isUnreachable = false;
  try {
    yield snapshot();
    for (final receiveTimeout in const [null, _slowSeriesTimeout]) {
      final queue = Queue.of(receiveTimeout == null ? pending : [...failed]);
      final running = <int, Future<(int, Object?)>>{};
      var failuresInARow = 0;
      while (queue.isNotEmpty || running.isNotEmpty) {
        while (queue.isNotEmpty && running.length < _batchSize) {
          final id = queue.removeFirst();
          running[id] = lookUp(id, receiveTimeout);
        }
        final (id, error) = await Future.any(running.values);
        running.remove(id);
        if (error == null) {
          failed.remove(id);
        } else {
          failed.add(id);
        }
        // Too slow for the first timeout is not down: those are asked again.
        final isSlow =
            receiveTimeout == null && error != null && _isReceiveTimeout(error);
        failuresInARow = error == null || isSlow ? 0 : failuresInARow + 1;
        if (failuresInARow == _batchSize) {
          // The server is unreachable; the rest would only fail one by one.
          isUnreachable = true;
          failed.addAll(queue);
          queue.clear();
        }
        yield snapshot(failed: failed.length);
      }
      if (failed.isEmpty || isUnreachable) break;
    }
    yield snapshot(failed: failed.length, isComplete: true);
  } finally {
    await store.save(stored);
  }
});

/// Series found so far with [PersonQuery] in the cast.
final personSeriesProvider = Provider.autoDispose
    .family<List<Series>, PersonQuery>((ref, person) {
      final index = ref.watch(seriesCastIndexProvider).valueOrNull;
      if (index == null) return const [];
      final library = ref.watch(seriesProvider).valueOrNull ?? const [];
      return library
          .where(
            (series) =>
                series.tvdbId != person.excludedSeriesTvdbId &&
                index.features(person, series.tvdbId),
          )
          .toList();
    });
