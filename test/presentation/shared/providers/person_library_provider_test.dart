import 'dart:async';

import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/data/api/media_metadata_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/movie_repository.dart';
import 'package:arrmate/domain/repositories/series_repository.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/shared/providers/media_preview_details_provider.dart';
import 'package:arrmate/presentation/shared/providers/person_library_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockMovieRepository extends Mock implements MovieRepository {}

class _MockSeriesRepository extends Mock implements SeriesRepository {}

class _FakeMetadataService extends MediaMetadataService {
  _FakeMetadataService(this.casts);

  /// Cast by TVDB id; a missing entry fails.
  final Map<int, List<String>> casts;

  /// Series that only answer when given more than the default time.
  final slow = <int>{};

  /// Answers held back until completed, by TVDB id.
  final held = <int, Completer<void>>{};
  final requested = <int>[];

  @override
  Future<List<String>> getSeriesCastNames(
    int tvdbId, {
    Duration? receiveTimeout,
  }) async {
    requested.add(tvdbId);
    await held[tvdbId]?.future;
    if (slow.contains(tvdbId) && receiveTimeout == null) {
      throw DioException.receiveTimeout(
        timeout: const Duration(seconds: 15),
        requestOptions: RequestOptions(),
      );
    }
    return casts[tvdbId] ?? (throw Exception('offline'));
  }
}

Movie _movie(int id, {int? metadataId}) => Movie.fromJson({
  'id': id,
  'tmdbId': id * 100,
  'title': 'Movie $id',
  'added': '2025-01-01T00:00:00Z',
  'alternateTitles': [
    if (metadataId != null) {'title': 'Alt', 'movieMetadataId': metadataId},
  ],
});

Series _series(int id) => Series.fromJson({
  'id': id,
  'tvdbId': id * 100,
  'title': 'Series $id',
  'sortTitle': 'series $id',
  'year': 2008,
  'status': 'ended',
  'added': '2008-01-20T00:00:00Z',
  'seasons': <dynamic>[],
});

void main() {
  late _MockMovieRepository movies;
  late _MockSeriesRepository series;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    movies = _MockMovieRepository();
    series = _MockSeriesRepository();
  });

  ProviderContainer container(
    _FakeMetadataService service, {
    bool isWeb = false,
  }) {
    final container = ProviderContainer(
      overrides: [
        movieRepositoryProvider.overrideWithValue(movies),
        seriesRepositoryProvider.overrideWithValue(series),
        mediaMetadataServiceProvider.overrideWithValue(service),
        platformCapabilitiesProvider.overrideWithValue(
          PlatformCapabilities.forPlatform(
            isWeb: isWeb,
            targetPlatform: TargetPlatform.android,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<SeriesCastIndex> completeIndex(ProviderContainer container) async {
    container.listen(seriesCastIndexProvider, (_, _) {});
    while (true) {
      final index = container.read(seriesCastIndexProvider).valueOrNull;
      if (index != null && index.isComplete) return index;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  group('personMoviesProvider', () {
    test('should match by metadata id and leave the origin out', () async {
      // Given: movie 3 has no alternate title, movie 4 is by someone else.
      when(() => movies.getMovies()).thenAnswer(
        (_) async => [
          _movie(1, metadataId: 11),
          _movie(2, metadataId: 12),
          _movie(3),
          _movie(4),
        ],
      );
      when(() => movies.getCreditIndex()).thenAnswer(
        (_) async => MovieCreditIndex.fromJson(const [
          {'personName': 'A', 'personTmdbId': 5, 'movieMetadataId': 11},
          {'personName': 'A', 'personTmdbId': 5, 'movieMetadataId': 12},
          {'personName': 'A', 'personTmdbId': 5, 'movieMetadataId': 13},
          {'personName': 'B', 'personTmdbId': 6, 'movieMetadataId': 14},
        ]),
      );
      for (final (id, metadataId) in [(3, 13), (4, 14)]) {
        when(() => movies.getMovieCredits(id)).thenAnswer(
          (_) async => [
            CreditEntry(name: 'X', isCast: true, movieMetadataId: metadataId),
          ],
        );
      }

      // When
      final result = await container(_FakeMetadataService({})).read(
        personMoviesProvider(
          const PersonQuery(name: 'A', tmdbId: 5, excludedMovieTmdbId: 100),
        ).future,
      );

      // Then
      expect(result.movies.map((movie) => movie.id), [2, 3]);
      expect(result.uncheckedIds, isEmpty);
      verifyNever(() => movies.getMovieCredits(1));
    });
  });

  group('personMoviesProvider without alternate titles', () {
    const person = PersonQuery(name: 'A', tmdbId: 5);

    setUp(() {
      when(() => movies.getMovies()).thenAnswer((_) async => [_movie(1)]);
      when(() => movies.getCreditIndex()).thenAnswer(
        (_) async => MovieCreditIndex.fromJson(const [
          {'personName': 'A', 'personTmdbId': 5, 'movieMetadataId': 11},
        ]),
      );
    });

    test('should report a failed lookup and recover on retry', () async {
      // Given
      var isOnline = false;
      when(() => movies.getMovieCredits(1)).thenAnswer((_) async {
        if (!isOnline) throw Exception('offline');
        return const [
          CreditEntry(name: 'A', isCast: true, movieMetadataId: 11),
        ];
      });
      final scope = container(_FakeMetadataService({}));
      final provider = personMoviesProvider(person);
      scope.listen(provider, (_, _) {});

      // When
      final partial = await scope.read(provider.future);
      isOnline = true;
      scope.invalidate(movieMetadataIdProvider(1));
      final recovered = await scope.read(provider.future);

      // Then
      expect(partial, const PersonMovies(uncheckedIds: [1]));
      expect(recovered.movies.single.id, 1);
      expect(recovered.uncheckedIds, isEmpty);
    });

    test('should ask again for credits that were still empty', () async {
      // Given
      var credits = const <CreditEntry>[];
      when(() => movies.getMovieCredits(1)).thenAnswer((_) async => credits);
      final scope = container(_FakeMetadataService({}));
      final provider = personMoviesProvider(person);

      // When: the sheet is closed and opened again.
      final first = scope.listen(provider, (_, _) {});
      final before = await scope.read(provider.future);
      first.close();
      await pumpEventQueue();
      credits = const [
        CreditEntry(name: 'A', isCast: true, movieMetadataId: 11),
      ];
      scope.listen(provider, (_, _) {});
      final after = await scope.read(provider.future);

      // Then
      expect(before, const PersonMovies());
      expect(after.movies.single.id, 1);
    });
  });

  group('seriesCastIndexProvider', () {
    test('should find a person by name and reuse the stored cast', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [_series(1), _series(2), _series(3)]);
      final service = _FakeMetadataService({
        100: ['Penélope Cruz'],
        200: ['Penelope Cruz'],
        300: ['Someone Else'],
      });
      const person = PersonQuery(
        name: 'Penélope Cruz',
        excludedSeriesTvdbId: 100,
      );

      // When
      final first = container(service);
      await completeIndex(first);
      final found = first.read(personSeriesProvider(person));
      await pumpEventQueue();
      final second = await completeIndex(container(service));

      // Then
      expect(found.map((item) => item.id), [2]);
      expect(second.castByTvdbId, hasLength(3));
      expect(service.requested, [100, 200, 300]);
    });

    test('should stop and report the rest when the server is down', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [for (var i = 1; i <= 20; i++) _series(i)]);
      final service = _FakeMetadataService({});

      // When
      final index = await completeIndex(container(service));

      // Then
      expect(index.failed, 20);
      expect(service.requested.length, lessThan(20));
    });

    test('should ask a slow series again with more time', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [_series(1), _series(2)]);
      final service = _FakeMetadataService({
        100: ['A'],
        200: ['B'],
      })..slow.add(100);

      // When
      final index = await completeIndex(container(service));

      // Then
      expect(index.failed, 0);
      expect(index.castByTvdbId.keys, {100, 200});
      expect(service.requested, [100, 200, 100]);
    });

    test('should not take a run of slow series for a dead server', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [for (var i = 11; i <= 24; i++) _series(i)]);
      final service = _FakeMetadataService({
        for (var i = 11; i <= 24; i++) i * 100: ['A'],
      })..slow.addAll([for (var i = 11; i <= 22; i++) i * 100]);

      // When
      final index = await completeIndex(container(service));

      // Then
      expect(index.failed, 0);
      expect(index.castByTvdbId, hasLength(14));
    });

    test('should report a series that fails both times', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [_series(1), _series(2)]);
      final service = _FakeMetadataService({
        200: ['B'],
      });

      // When
      final index = await completeIndex(container(service));

      // Then
      expect(index.failed, 1);
      expect(service.requested, [100, 200, 100]);
    });

    test('should not hold the other series back for a slow one', () async {
      // Given
      when(
        () => series.getSeries(),
      ).thenAnswer((_) async => [for (var i = 1; i <= 20; i++) _series(i)]);
      final service = _FakeMetadataService({
        for (var i = 1; i <= 20; i++) i * 100: ['A'],
      })..held[100] = Completer<void>();
      final providers = container(service);

      // When
      providers.listen(seriesCastIndexProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Then
      final waiting = providers.read(seriesCastIndexProvider).requireValue;
      expect(waiting.isComplete, isFalse);
      expect(waiting.castByTvdbId, hasLength(19));

      service.held[100]!.complete();
      final index = await completeIndex(providers);
      expect(index.castByTvdbId, hasLength(20));
    });

    test('should not ask the metadata server in the web build', () async {
      // Given
      when(() => series.getSeries()).thenAnswer((_) async => [_series(1)]);
      final service = _FakeMetadataService({});

      // When
      final index = await completeIndex(container(service, isWeb: true));

      // Then
      expect(index.isSupported, isFalse);
      expect(service.requested, isEmpty);
    });
  });
}
