import 'dart:async';

import 'package:arrmate/data/api/api.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/repositories.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instance_tags_provider.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/activity/qbittorrent/change_location_sheet.dart';
import 'package:arrmate/presentation/screens/activity/widgets/add_torrent_sheet.dart';
import 'package:arrmate/presentation/screens/movies/movie_add_sheet.dart';
import 'package:arrmate/presentation/screens/movies/movie_edit_screen.dart';
import 'package:arrmate/presentation/screens/series/series_add_sheet.dart';
import 'package:arrmate/presentation/screens/series/series_edit_screen.dart';
import 'package:arrmate/presentation/shared/providers/formatted_options_provider.dart';
import 'package:arrmate/presentation/shared/providers/media_preview_details_provider.dart';
import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:arrmate/presentation/widgets/operation_feedback.dart';
import 'package:arrmate/presentation/tour/tour_mock_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/localized_app.dart';
import '../../../helpers/progress_evidence.dart';

class _Radarr extends Mock implements RadarrApi {}

class _Sonarr extends Mock implements SonarrApi {}

class _Movies extends Mock implements MovieRepository {}

class _Series extends Mock implements SeriesRepository {}

class _Qbit extends Mock implements QBittorrentService {}

class _Metadata extends Mock implements MediaMetadataService {}

const _profiles = [QualityProfile(id: 1, name: 'HD')];
const _folders = [
  RootFolder(id: 1, path: '/source'),
  RootFolder(id: 2, path: '/destination'),
];

Future<void> _open(
  WidgetTester tester,
  Widget page,
  List<Override> overrides, {
  void Function(BuildContext)? openModal,
}) async {
  await tester.binding.setSurfaceSize(
    openModal != null ? const Size(390, 844) : const Size(820, 1000),
  );
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () {
              if (openModal != null) {
                openModal(context);
              } else {
                context.push('/operation');
              }
            },
            child: const Text('Open'),
          ),
        ),
      ),
      GoRoute(
        path: '/operation',
        builder: (_, _) => Scaffold(body: page),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        theme: AppTheme.light(AppColorScheme.blue),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _phase(WidgetTester tester, String message) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text(message), findsOneWidget);
  expect(find.byType(LinearProgressIndicator), findsOneWidget);
  expect(
    tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value,
    isNull,
  );
  expect(tester.takeException(), isNull);
}

void main() {
  final movie = TourMockData.movies()
      .firstWhere((movie) => movie.isDownloaded)
      .copyWith(
        rootFolderPath: '/source',
        path: '/source/Movie',
        qualityProfileId: 1,
      );
  final series = TourMockData.series().first.copyWith(
    rootFolderPath: '/source',
    path: '/source/Series',
    qualityProfileId: 1,
  );
  final torrent = Torrent.fromJson({
    'hash': 'synthetic',
    'name': 'Test data',
    'save_path': '/source',
  });
  setUpAll(() {
    registerFallbackValue(movie);
    registerFallbackValue(series);
    registerFallbackValue(
      const AddTorrentRequest(urls: 'https://example.invalid/file.torrent'),
    );
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final movieKind in [true, false]) {
    final service = movieKind ? 'Radarr' : 'Sonarr';
    for (final fails in [false, true]) {
      testWidgets(
        '$service move request waits for acknowledgment (failure=$fails)',
        (tester) async {
          final movies = _Movies();
          final shows = _Series();
          final pending = Completer<void>();
          when(movies.getQualityProfiles).thenAnswer((_) async => _profiles);
          when(movies.getRootFolders).thenAnswer((_) async => _folders);
          when(shows.getQualityProfiles).thenAnswer((_) async => _profiles);
          when(shows.getRootFolders).thenAnswer((_) async => _folders);
          when(() => movies.updateMovie(any(), moveFiles: true)).thenAnswer((
            _,
          ) async {
            await pending.future;
            return movie;
          });
          when(() => shows.updateSeries(any(), moveFiles: true)).thenAnswer((
            _,
          ) async {
            await pending.future;
            return series;
          });
          await _open(
            tester,
            movieKind
                ? MovieEditScreen(movie: movie)
                : SeriesEditScreen(series: series),
            [
              movieRepositoryProvider.overrideWithValue(movies),
              seriesRepositoryProvider.overrideWithValue(shows),
              currentRadarrInstanceProvider.overrideWithValue(
                Instance(id: 'movie', type: InstanceType.radarr),
              ),
              currentSonarrInstanceProvider.overrideWithValue(
                Instance(id: 'series', type: InstanceType.sonarr),
              ),
              instanceTagsProvider.overrideWith((ref, instance) async => []),
            ],
          );
          final rootDropdown = movieKind
              ? find.byType(DropdownButtonFormField<String>).last
              : find.byType(DropdownButton<String>).last;
          await tester.ensureVisible(rootDropdown);
          await tester.tap(rootDropdown);
          await tester.pumpAndSettle();
          await tester.tap(find.text('/destination').last);
          await tester.pumpAndSettle();
          await tester.tap(
            movieKind ? find.byIcon(Icons.save) : find.text('Save'),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(movieKind ? 'Yes' : 'Yes, Move Files'));
          await _phase(tester, 'Sending move request to $service…');
          expect(find.text('Destination: /destination'), findsOneWidget);
          expect(find.textContaining('From: /source/'), findsOneWidget);
          if (fails) {
            pending.completeError(StateError('mock rejected'));
          } else {
            pending.complete();
          }
          await tester.pumpAndSettle();
          if (fails) {
            expect(find.textContaining('mock rejected'), findsOneWidget);
            expect(rootDropdown, findsOneWidget);
          } else {
            expect(
              find.text(
                'Move request accepted. Check the server for completion.',
              ),
              findsOneWidget,
            );
            expect(find.text('Open'), findsOneWidget);
          }
          if (movieKind) {
            verify(() => movies.updateMovie(any(), moveFiles: true)).called(1);
          } else {
            verify(() => shows.updateSeries(any(), moveFiles: true)).called(1);
          }
        },
      );
    }
    for (final failure in ['none', 'send', 'refresh']) {
      testWidgets(
        '$service add shows request then refresh (failure=$failure)',
        (tester) async {
          final radarr = _Radarr();
          final sonarr = _Sonarr();
          final movies = _Movies();
          final shows = _Series();
          final metadata = _Metadata();
          final pending = Completer<void>();
          final refresh = Completer<void>();
          when(() => radarr.addMovie(any())).thenAnswer((_) async {
            await pending.future;
            return movie;
          });
          when(() => sonarr.addSeries(any())).thenAnswer((_) async {
            await pending.future;
            return series;
          });
          when(movies.getMovies).thenAnswer((_) async {
            await refresh.future;
            return [movie];
          });
          when(shows.getSeries).thenAnswer((_) async {
            await refresh.future;
            return [series];
          });
          when(
            () => metadata.getMovieDetails(any()),
          ).thenAnswer((_) async => const MediaPreviewDetails());
          when(
            () => metadata.getSeriesDetails(any()),
          ).thenAnswer((_) async => const MediaPreviewDetails());
          await _open(
            tester,
            movieKind
                ? MovieAddSheet(initialMovie: movie, embedded: true)
                : SeriesAddSheet(initialSeries: series, embedded: true),
            [
              radarrApiProvider.overrideWithValue(radarr),
              sonarrApiProvider.overrideWithValue(sonarr),
              movieRepositoryProvider.overrideWithValue(movies),
              seriesRepositoryProvider.overrideWithValue(shows),
              mediaMetadataServiceProvider.overrideWithValue(metadata),
              currentRadarrInstanceProvider.overrideWithValue(
                Instance(id: 'movie', type: InstanceType.radarr),
              ),
              currentSonarrInstanceProvider.overrideWithValue(
                Instance(id: 'series', type: InstanceType.sonarr),
              ),
              movieQualityProfilesProvider.overrideWith(
                (ref) async => _profiles,
              ),
              seriesQualityProfilesProvider.overrideWith(
                (ref) async => _profiles,
              ),
              movieRootFoldersProvider.overrideWith((ref) async => _folders),
              seriesRootFoldersProvider.overrideWith((ref) async => _folders),
              instanceTagsProvider.overrideWith((ref, instance) async => []),
            ],
          );
          await tester.ensureVisible(find.text('Configure Addition'));
          await tester.tap(find.text('Configure Addition'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Add').last);
          await _phase(tester, 'Sending add request to $service…');
          if (failure == 'send') {
            pending.completeError(StateError('mock rejected'));
            await tester.pumpAndSettle();
            expect(find.textContaining('mock rejected'), findsOneWidget);
            expect(find.text('Add'), findsOneWidget);
            return;
          }
          pending.complete();
          await _phase(tester, 'Request accepted. Refreshing the library…');
          if (failure == 'refresh') {
            refresh.completeError(StateError('mock unavailable'));
          } else {
            refresh.complete();
          }
          await tester.pumpAndSettle();
          expect(find.text('Open'), findsOneWidget);
          if (failure == 'refresh') {
            expect(
              find.textContaining('could not be refreshed'),
              findsOneWidget,
            );
          }
          if (movieKind) {
            verify(() => radarr.addMovie(any())).called(1);
          } else {
            verify(() => sonarr.addSeries(any())).called(1);
          }
        },
      );
    }
  }
  for (final fails in [false, true]) {
    testWidgets(
      'qBittorrent move holds progress and reports ACK or failure ($fails)',
      (tester) async {
        final service = _Qbit();
        final pending = Completer<void>();
        when(service.allowAuthenticationRetry).thenReturn(null);
        when(service.getTorrents).thenAnswer((_) async => [torrent]);
        when(
          () => service.setTorrentLocation(['synthetic'], '/destination'),
        ).thenAnswer((_) => pending.future);
        await prepareProgressEvidence(tester);
        final evidence = 'move-${fails ? 'reject' : 'accept'}';
        await _open(
          tester,
          const SizedBox(),
          [qbittorrentServiceProvider.overrideWithValue(service)],
          openModal: (context) => ChangeLocationSheet.show(context, torrent),
        );
        await captureProgress(tester, '$evidence-before');
        await tester.enterText(find.byType(TextFormField), '/destination');
        await tester.tap(find.text('Move'));
        await _phase(tester, 'Sending move request to qBittorrent…');
        expect(find.text('From: /source'), findsOneWidget);
        expect(find.text('Destination: /destination'), findsOneWidget);
        expect(
          tester.getSize(find.byType(OperationFeedback)).height,
          lessThan(400),
        );
        await tester.drag(find.byType(OperationFeedback), const Offset(0, 650));
        await _phase(tester, 'Sending move request to qBittorrent…');
        await captureProgress(tester, '$evidence-drag-blocked');
        if (fails) {
          pending.completeError(StateError('mock rejected'));
        } else {
          pending.complete();
        }
        await tester.pumpAndSettle();
        expect(
          fails
              ? find.textContaining('mock rejected')
              : find.text(
                  'Move request accepted. Check the server for completion.',
                ),
          findsOneWidget,
        );
        expect(fails ? find.text('Move') : find.text('Open'), findsOneWidget);
        await captureProgress(tester, '$evidence-result');
        verify(
          () => service.setTorrentLocation(['synthetic'], '/destination'),
        ).called(1);
      },
    );
  }
  for (final fails in [false, true]) {
    testWidgets('qBittorrent add keeps send and refresh separate ($fails)', (
      tester,
    ) async {
      final service = _Qbit();
      final pending = Completer<void>();
      final refresh = Completer<List<Torrent>>();
      var reads = 0;
      when(service.allowAuthenticationRetry).thenReturn(null);
      when(
        service.getTorrents,
      ).thenAnswer((_) => ++reads == 1 ? Future.value([]) : refresh.future);
      when(service.getCategories).thenAnswer((_) async => []);
      when(service.getTags).thenAnswer((_) async => []);
      when(
        () => service.addTorrentUrl(any()),
      ).thenAnswer((_) => pending.future);
      await prepareProgressEvidence(tester);
      final evidence = 'add-${fails ? 'reject' : 'accept'}';
      await _open(tester, const SizedBox(), [
        qbittorrentServiceProvider.overrideWithValue(service),
        currentQBittorrentInstanceProvider.overrideWithValue(null),
      ], openModal: AddTorrentSheet.show);
      await captureProgress(tester, '$evidence-before');
      await tester.enterText(
        find.byType(TextFormField).first,
        'https://example.invalid/file.torrent',
      );
      final submit = find.widgetWithText(FilledButton, 'Add Torrent');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await _phase(tester, 'Sending add request to qBittorrent…');
      await tester.drag(find.byType(OperationFeedback), const Offset(0, 650));
      await _phase(tester, 'Sending add request to qBittorrent…');
      await captureProgress(tester, '$evidence-drag-blocked');
      if (fails) {
        pending.completeError(StateError('mock rejected'));
        await tester.pumpAndSettle();
        expect(find.textContaining('mock rejected'), findsOneWidget);
      } else {
        pending.complete();
        await _phase(tester, 'Request accepted. Refreshing the torrent list…');
        await tester.drag(find.byType(OperationFeedback), const Offset(0, 650));
        await _phase(tester, 'Request accepted. Refreshing the torrent list…');
        await captureProgress(tester, '$evidence-refresh-drag-blocked');
        refresh.complete([torrent]);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Torrent request accepted. Check the torrent list for download status.',
          ),
          findsOneWidget,
        );
      }
      await captureProgress(tester, '$evidence-result');
      verify(() => service.addTorrentUrl(any())).called(1);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
