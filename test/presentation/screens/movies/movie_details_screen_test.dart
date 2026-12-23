import 'package:arrmate/core/services/purge_service.dart';
import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/domain/models/models.dart';

import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/movies/providers/movies_provider.dart';
import 'package:arrmate/presentation/screens/movies/movie_details_screen.dart';
import 'package:arrmate/presentation/screens/movies/providers/movie_details_provider.dart';
import 'package:arrmate/presentation/screens/movies/providers/movie_metadata_provider.dart';
import 'package:arrmate/presentation/shared/providers/formatted_options_provider.dart';
import 'package:arrmate/presentation/shared/providers/person_library_provider.dart';
import 'package:arrmate/presentation/widgets/media/poster_viewer.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../helpers/localized_app.dart';

class MockPurgeService extends Mock implements PurgeService {}

/// A movie list that counts how many times it was built.
class _CountingMovies extends MoviesNotifier {
  static int builds = 0;

  @override
  Future<List<Movie>> build() async {
    builds++;
    return [];
  }
}

const _credits = MediaPreviewDetails(
  cast: [MediaCredit(name: 'Jackie Chan', role: 'Wong Tak-Chung')],
  crew: [MediaCredit(name: 'Larry Yang', role: 'Director')],
);

// Mock models
final mockInstance = Instance(
  id: '1',
  name: 'Test Instance',
  url: 'http://localhost:7878',
  apiKey: 'apikey',
  type: InstanceType.radarr,
);

Movie createMockMovie({
  List<MediaImage> images = const [],
  MovieRatings? ratings,
  String? imdbId,
  String? youTubeTrailerId,
}) {
  return Movie(
    tmdbId: 123,
    imdbId: imdbId,
    title: 'Test Movie',
    sortTitle: 'Test Movie',
    year: 2023,
    runtime: 120,
    status: MovieStatus.released,
    isAvailable: true,
    minimumAvailability: MovieStatus.released,
    monitored: true,
    qualityProfileId: 1,
    added: DateTime.now(),
    youTubeTrailerId: youTubeTrailerId,
    images: images,
    ratings: ratings,
    genres: ['Action'],
    tags: [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'MovieDetailsScreen should render the background with the framework image on web',
    (tester) async {
      // Given
      const remoteUrl = 'http://remote.com/fanart.jpg';
      final media = createMockMovie(
        images: [
          MediaImage(
            coverType: 'fanart',
            url: '/local/fanart.jpg',
            remoteUrl: remoteUrl,
          ),
        ],
      );

      // When
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformCapabilitiesProvider.overrideWithValue(
              PlatformCapabilities.forPlatform(
                isWeb: true,
                targetPlatform: TargetPlatform.linux,
              ),
            ),
            currentRadarrInstanceProvider.overrideWithValue(mockInstance),
            movieDetailsProvider(1).overrideWith((ref) => media),
            movieFilesProvider(1).overrideWith((ref) async => []),
            movieExtraFilesProvider(1).overrideWith((ref) async => []),
            libraryMovieCreditsProvider(
              1,
            ).overrideWith((ref) async => _credits),
            movieHistoryProvider(1).overrideWith((ref) async => []),
            movieQualityProfilesProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: MovieDetailsScreen(movieId: 1),
          ),
        ),
      );
      await tester.pump();

      // Then
      final background = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is NetworkImage &&
            (widget.image as NetworkImage).url == remoteUrl,
      );
      expect(background, findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsNothing);
    },
  );

  testWidgets(
    'MovieDetailsScreen should prefer remoteUrl for background if available',
    (tester) async {
      const remoteUrl = 'http://remote.com/image.jpg';
      final movie = createMockMovie(
        images: [
          MediaImage(
            coverType: 'fanart',
            url: '/local/image.jpg',
            remoteUrl: remoteUrl,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentRadarrInstanceProvider.overrideWithValue(mockInstance),
            movieDetailsProvider(1).overrideWith((ref) => movie),
            movieFilesProvider(1).overrideWith((ref) async => []),
            movieExtraFilesProvider(1).overrideWith((ref) async => []),
            libraryMovieCreditsProvider(
              1,
            ).overrideWith((ref) async => _credits),
            movieHistoryProvider(1).overrideWith((ref) async => []),
            movieQualityProfilesProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: MovieDetailsScreen(movieId: 1),
          ),
        ),
      );

      await tester.pump();

      final imageFinder = find.byWidgetPredicate((widget) {
        if (widget is CachedNetworkImage) {
          return widget.imageUrl == remoteUrl;
        }
        return false;
      });

      expect(imageFinder, findsOneWidget);
    },
  );

  testWidgets(
    'MovieDetailsScreen should fall back to local URL with auth headers if remoteUrl is missing',
    (tester) async {
      const localUrl = '/local/image.jpg';
      final movie = createMockMovie(
        images: [
          MediaImage(coverType: 'fanart', url: localUrl, remoteUrl: null),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentRadarrInstanceProvider.overrideWithValue(mockInstance),
            movieDetailsProvider(1).overrideWith((ref) => movie),
            movieFilesProvider(1).overrideWith((ref) async => []),
            movieExtraFilesProvider(1).overrideWith((ref) async => []),
            libraryMovieCreditsProvider(
              1,
            ).overrideWith((ref) async => _credits),
            movieHistoryProvider(1).overrideWith((ref) async => []),
            movieQualityProfilesProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: MovieDetailsScreen(movieId: 1),
          ),
        ),
      );

      await tester.pump();

      final expectedUrl = 'http://localhost:7878/local/image.jpg';

      final imageFinder = find.byWidgetPredicate((widget) {
        if (widget is CachedNetworkImage) {
          return widget.imageUrl == expectedUrl &&
              widget.httpHeaders?['X-Api-Key'] == 'apikey';
        }
        return false;
      });

      expect(imageFinder, findsOneWidget);
    },
  );

  testWidgets(
    'MovieDetailsScreen should show fallback container if no images',
    (tester) async {
      final movie = createMockMovie(images: []);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentRadarrInstanceProvider.overrideWithValue(mockInstance),
            movieDetailsProvider(1).overrideWith((ref) => movie),
            movieFilesProvider(1).overrideWith((ref) async => []),
            movieExtraFilesProvider(1).overrideWith((ref) async => []),
            libraryMovieCreditsProvider(
              1,
            ).overrideWith((ref) async => _credits),
            movieHistoryProvider(1).overrideWith((ref) async => []),
            movieQualityProfilesProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: MovieDetailsScreen(movieId: 1),
          ),
        ),
      );

      await tester.pump();

      final backgroundStackFinder = find.descendant(
        of: find.byType(SliverAppBar),
        matching: find.byType(Stack),
      );

      final cachedImageInBackground = find.descendant(
        of: backgroundStackFinder,
        matching: find.byType(CachedNetworkImage),
      );

      expect(cachedImageInBackground, findsNothing);
    },
  );

  testWidgets('MovieDetailsScreen should show ratings and external actions', (
    tester,
  ) async {
    // Given
    final movie = createMockMovie(
      imdbId: 'tt1234567',
      youTubeTrailerId: 'dQw4w9WgXcQ',
      ratings: const MovieRatings(
        imdb: MovieRating(votes: 10, value: 8.1),
        tmdb: MovieRating(votes: 10, value: 7.4),
        rottenTomatoes: MovieRating(votes: 0, value: 88),
        metacritic: MovieRating(votes: 0, value: 80),
        trakt: MovieRating(votes: 10, value: 7.6),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRadarrInstanceProvider.overrideWithValue(mockInstance),
          movieDetailsProvider(1).overrideWith((ref) => movie),
          movieFilesProvider(1).overrideWith((ref) async => []),
          movieExtraFilesProvider(1).overrideWith((ref) async => []),
          libraryMovieCreditsProvider(1).overrideWith((ref) async => _credits),
          movieHistoryProvider(1).overrideWith((ref) async => []),
          movieQualityProfilesProvider.overrideWith((ref) async => []),
        ],
        child: const MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: MovieDetailsScreen(movieId: 1),
        ),
      ),
    );
    await tester.pump();

    // When
    final actionLabels = find.text('Letterboxd', skipOffstage: false);

    // Then
    expect(find.text('RT 88%'), findsOneWidget);
    expect(find.text('IMDb 8.1'), findsOneWidget);
    expect(find.text('TMDb 74%'), findsOneWidget);
    expect(find.text('Metacritic 80'), findsOneWidget);
    expect(find.text('Trakt 76%'), findsOneWidget);
    expect(find.text('Trailer'), findsOneWidget);
    expect(actionLabels, findsOneWidget);
    expect(find.text('Jackie Chan', skipOffstage: false), findsOneWidget);
    expect(find.text('Larry Yang', skipOffstage: false), findsOneWidget);
  });

  testWidgets('MovieDetailsScreen should open the poster viewer', (
    tester,
  ) async {
    // Given
    final movie = createMockMovie();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRadarrInstanceProvider.overrideWithValue(mockInstance),
          movieDetailsProvider(1).overrideWith((ref) => movie),
          movieFilesProvider(1).overrideWith((ref) async => []),
          movieExtraFilesProvider(1).overrideWith((ref) async => []),
          libraryMovieCreditsProvider(1).overrideWith((ref) async => _credits),
          movieHistoryProvider(1).overrideWith((ref) async => []),
          movieQualityProfilesProvider.overrideWith((ref) async => []),
        ],
        child: const MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: MovieDetailsScreen(movieId: 1),
        ),
      ),
    );
    await tester.pump();

    // When
    await tester.tap(find.byKey(const Key('viewMoviePoster')));
    await tester.pumpAndSettle();

    // Then
    expect(find.byType(PosterViewer), findsOneWidget);
  });

  testWidgets('MovieDetailsScreen should reload the movie list when a purge '
      'fails after the catalog entry was deleted', (tester) async {
    // Given a purge that fails halfway, once the movie is out of Radarr
    SharedPreferences.setMockInitialValues({});
    registerFallbackValue(SeedingAction.deleteAll);
    _CountingMovies.builds = 0;
    final purgeService = MockPurgeService();
    when(
      () => purgeService.previewMovie(
        any(),
        minimumSeedingSeconds: any(named: 'minimumSeedingSeconds'),
      ),
    ).thenAnswer(
      (_) async => const PurgePreview(
        torrentsToDelete: [],
        crossSeedCandidates: [],
        belowThreshold: [],
        qbittorrentSkipped: true,
      ),
    );
    when(
      () => purgeService.purgeMovieWithAction(
        any(),
        action: any(named: 'action'),
        minimumSeedingSeconds: any(named: 'minimumSeedingSeconds'),
        approvedCrossSeedHashes: any(named: 'approvedCrossSeedHashes'),
      ),
    ).thenThrow(StateError('qBittorrent down'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRadarrInstanceProvider.overrideWithValue(mockInstance),
          movieDetailsProvider(1).overrideWith((ref) => createMockMovie()),
          movieFilesProvider(1).overrideWith((ref) async => []),
          movieExtraFilesProvider(1).overrideWith((ref) async => []),
          libraryMovieCreditsProvider(1).overrideWith((ref) async => _credits),
          movieHistoryProvider(1).overrideWith((ref) async => []),
          movieQualityProfilesProvider.overrideWith((ref) async => []),
          moviesProvider.overrideWith(_CountingMovies.new),
          purgeServiceProvider.overrideWithValue(purgeService),
        ],
        child: MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Consumer(
            builder: (context, ref, _) {
              ref.watch(moviesProvider);
              return MovieDetailsScreen(movieId: 1);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_CountingMovies.builds, 1);

    // When the user purges the movie
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Purge'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Purge'));
    await tester.pumpAndSettle();

    // Then the error is shown and the list is read again
    expect(find.textContaining('Failed to purge'), findsOneWidget);
    expect(_CountingMovies.builds, 2);
  });
}
