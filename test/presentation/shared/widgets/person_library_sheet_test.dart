import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/queue_lookup_provider.dart';
import 'package:arrmate/presentation/shared/providers/person_library_provider.dart';
import 'package:arrmate/presentation/shared/widgets/media_preview_details.dart';
import 'package:arrmate/presentation/shared/widgets/person_library_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../helpers/localized_app.dart';

const _person = PersonQuery(
  name: 'Jackie Chan',
  tmdbId: 18897,
  excludedMovieTmdbId: 100,
);

final _movie = Movie.fromJson(const {
  'id': 2,
  'tmdbId': 200,
  'title': 'Rush Hour',
  'added': '2025-01-01T00:00:00Z',
});

final _series = Series.fromJson(const {
  'id': 3,
  'tvdbId': 300,
  'title': 'Jackie Chan Adventures',
  'sortTitle': 'jackie chan adventures',
  'year': 2000,
  'status': 'ended',
  'added': '2008-01-20T00:00:00Z',
  'seasons': <dynamic>[],
});

Future<void> _openSheet(
  WidgetTester tester, {
  List<Movie> movies = const [],
  List<int> uncheckedIds = const [],
  List<Series> series = const [],
  SeriesCastIndex index = const SeriesCastIndex(
    castByTvdbId: {},
    total: 0,
    isComplete: true,
  ),
}) async {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: MediaPreviewCredits(
            details: const AsyncData(
              MediaPreviewDetails(
                cast: [MediaCredit(name: 'Jackie Chan', tmdbId: 18897)],
              ),
            ),
            onPersonTap: (credit) =>
                showPersonLibrarySheet(context, credit, movieTmdbId: 100),
          ),
        ),
      ),
      for (final type in ['movies', 'series'])
        GoRoute(
          path: '/$type/:id',
          builder: (_, state) =>
              Scaffold(body: Text('$type ${state.pathParameters['id']}')),
        ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        personMoviesProvider(_person).overrideWith(
          (_) async => PersonMovies(movies: movies, uncheckedIds: uncheckedIds),
        ),
        personSeriesProvider(_person).overrideWithValue(series),
        seriesCastIndexProvider.overrideWith((_) => Stream.value(index)),
        queueMediaLookupProvider.overrideWithValue(const AsyncLoading()),
        currentRadarrInstanceProvider.overrideWithValue(null),
        currentSonarrInstanceProvider.overrideWithValue(null),
      ],
      child: MaterialApp.router(
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        routerConfig: router,
      ),
    ),
  );
  await tester.tap(find.text('Jackie Chan'));
  // An unfinished lookup animates forever, so pumpAndSettle is not an option.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('should list the movies and series of the tapped person', (
    tester,
  ) async {
    await _openSheet(tester, movies: [_movie], series: [_series]);

    expect(find.text('In your library'), findsOneWidget);
    expect(find.text('Rush Hour'), findsOneWidget);
    expect(find.text('Jackie Chan Adventures'), findsOneWidget);
    expect(find.text('No results found'), findsNothing);
  });

  testWidgets('should open the title and come back to the origin', (
    tester,
  ) async {
    await _openSheet(tester, movies: [_movie]);

    await tester.tap(find.text('Rush Hour'));
    await tester.pumpAndSettle();
    expect(find.text('movies 2'), findsOneWidget);
    expect(find.byType(PersonLibrarySheet), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Cast'), findsOneWidget);
  });

  testWidgets('should say so when nothing else features the person', (
    tester,
  ) async {
    await _openSheet(tester);

    expect(
      find.text('No other title in your library features Jackie Chan.'),
      findsOneWidget,
    );
  });

  testWidgets('should show the progress instead of an early empty state', (
    tester,
  ) async {
    await _openSheet(
      tester,
      index: const SeriesCastIndex(castByTvdbId: {1: {}}, total: 8),
    );

    expect(
      find.text('Checking the cast of your series: 1 of 8'),
      findsOneWidget,
    );
    expect(find.textContaining('No other title'), findsNothing);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1 / 8,
    );
  });

  testWidgets('should not call the result empty with unchecked movies', (
    tester,
  ) async {
    await _openSheet(tester, uncheckedIds: [7]);

    expect(
      find.text('The credits of 1 movie could not be checked'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('No other title'), findsNothing);
  });

  testWidgets('should report series that could not be checked', (tester) async {
    await _openSheet(
      tester,
      index: const SeriesCastIndex(
        castByTvdbId: {},
        total: 3,
        failed: 3,
        isComplete: true,
      ),
    );

    expect(
      find.text('The cast of 3 series could not be checked'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });
}
