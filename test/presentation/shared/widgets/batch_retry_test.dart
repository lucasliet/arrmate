import 'dart:async';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/domain/repositories/movie_repository.dart';
import 'package:arrmate/domain/repositories/series_repository.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/movies/movies_screen.dart';
import 'package:arrmate/presentation/screens/movies/widgets/movie_card.dart';
import 'package:arrmate/presentation/screens/series/series_screen.dart';
import 'package:arrmate/presentation/screens/series/widgets/series_card.dart';
import 'package:arrmate/presentation/tour/tour_mock_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/localized_app.dart';
import '../../../helpers/retry_evidence.dart';

class _MovieRepo extends Mock implements MovieRepository {}

class _SeriesRepo extends Mock implements SeriesRepository {}

final _radarr = Instance(
  id: 'radarr',
  type: InstanceType.radarr,
  label: 'Fixture Radarr',
  url: 'http://radarr.invalid',
  alternativeUrl: 'http://radarr-alt.invalid',
  apiKey: 'fixture',
);
final _sonarr = Instance(
  id: 'sonarr',
  type: InstanceType.sonarr,
  label: 'Fixture Sonarr',
  url: 'http://sonarr.invalid',
  alternativeUrl: 'http://sonarr-alt.invalid',
  apiKey: 'fixture',
);

class _Instances extends InstancesNotifier {
  @override
  InstancesState build() => InstancesState(instances: [_radarr, _sonarr]);
  void replace(Instance instance) {
    state = state.copyWith(
      instances: [
        for (final current in state.instances)
          if (current.id == instance.id) instance else current,
      ],
    );
  }
}

void main() {
  setUpAll(() async {
    registerFallbackValue(TourMockData.movies().first);
    registerFallbackValue(TourMockData.series().first);
    await loadRetryEvidenceFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final movies in [true, false]) {
    for (final scenario in [
      'monitor',
      'network-monitor',
      'network-delete',
      'network-delete-files',
      'already-applied',
      'instance-changed',
      'credentials-changed',
      'alternate-config-changed',
      'delete',
      'delete-files',
      'new-file',
      'exclusion',
      'initial-target-change',
      'catalog-absent',
      'catalog-absent-after-confirm',
      'catalog-still-present',
      'catalog-readded',
      'catalog-read-failed',
      'catalog-generic-error',
      'catalog-target-changed',
    ]) {
      testWidgets('${movies ? 'Movies' : 'Series'} retry $scenario', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final mr = _MovieRepo();
        final sr = _SeriesRepo();
        final mrAlt = _MovieRepo();
        final srAlt = _SeriesRepo();
        final alternateWrites = <int>[];
        final networkScenario = scenario.startsWith('network-');
        final instances = _Instances();
        final ms = TourMockData.movies().take(3).toList();
        final ss = TourMockData.series().take(3).toList();
        final writes = <int>[];
        final singleFileWrites = <int>[];
        final freshReads = <int>[];
        final fileA = MediaFile(
          id: 10,
          path: '/fixture/a.mkv',
          size: 100,
          dateAdded: DateTime.utc(2025),
        );
        final fileB = MediaFile(
          id: 20,
          path: '/fixture/b.mkv',
          size: 150,
          dateAdded: DateTime.utc(2025),
        );
        final fileNew = MediaFile(
          id: 30,
          path: '/fixture/new.mkv',
          size: 150,
          dateAdded: DateTime.utc(2025),
        );
        final retryGate = Completer<void>();
        final verificationGate = Completer<void>();
        var secondFailed = false;
        var failedId = 2;
        var notFoundSeen = false;
        var verificationReads = 0;
        final catalogScenario = scenario.startsWith('catalog-');
        void checkItem(int id) {
          if (!secondFailed || !catalogScenario || id != failedId) return;
          if (scenario == 'catalog-absent-after-confirm' &&
              freshReads.length == 1) {
            return;
          }
          if (scenario == 'catalog-generic-error') {
            throw StateError('404 fixture proxy error');
          }
          notFoundSeen = true;
          throw const NotFoundError();
        }

        List<T> currentCatalog<T>(
          List<T> items,
          int Function(T) id,
          T Function(T) readded,
        ) {
          if (!notFoundSeen) return List.of(items);
          verificationReads++;
          if (scenario == 'catalog-read-failed') throw const ConnectionError();
          if (scenario == 'catalog-target-changed') {
            instances.replace(
              (movies ? _radarr : _sonarr).copyWith(
                url: 'http://changed.invalid',
              ),
            );
          }
          if (scenario == 'catalog-still-present') return List.of(items);
          if (scenario == 'catalog-readded') {
            return [
              for (final item in items)
                id(item) == failedId ? readded(item) : item,
            ];
          }
          return items
              .where((item) => id(item) != failedId && id(item) != writes.first)
              .toList();
        }

        Future<void> write(int id) async {
          writes.add(id);
          if (networkScenario) {
            expect(
              writes,
              hasLength(1),
              reason: 'primary repository must not handle later items',
            );
            final instance = movies ? _radarr : _sonarr;
            instances.replace(
              instance.copyWith(activeUrl: instance.alternativeUrl),
            );
            return;
          }
          if (id == failedId && !secondFailed) {
            secondFailed = true;
            throw StateError('Fixture refusal');
          }
          if (id == failedId) await retryGate.future;
        }

        when(mr.getMovies).thenAnswer(
          (_) async => currentCatalog(
            ms,
            (item) => item.id,
            (item) => item.copyWith(guid: 99),
          ),
        );
        when(sr.getSeries).thenAnswer(
          (_) async => currentCatalog(
            ss,
            (item) => item.id,
            (item) => item.copyWith(guid: 99),
          ),
        );
        when(() => mr.getMovie(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.first as int;
          freshReads.add(id);
          checkItem(id);
          return ms
              .firstWhere((item) => item.id == id)
              .copyWith(monitored: scenario != 'already-applied');
        });
        when(() => sr.getSeriesById(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.first as int;
          freshReads.add(id);
          checkItem(id);
          return ss
              .firstWhere((item) => item.id == id)
              .copyWith(monitored: scenario != 'already-applied');
        });
        when(() => mr.updateMovie(any())).thenAnswer((inv) async {
          final item = inv.positionalArguments.first as Movie;
          expect(item.monitored, false);
          await write(item.id);
          return item;
        });
        when(() => sr.updateSeries(any())).thenAnswer((inv) async {
          final item = inv.positionalArguments.first as Series;
          expect(item.monitored, false);
          await write(item.id);
          return item;
        });
        when(
          () => mr.deleteMovie(
            any(),
            deleteFiles: false,
            addExclusion: scenario == 'exclusion',
          ),
        ).thenAnswer((inv) => write(inv.positionalArguments.first as int));
        when(
          () => sr.deleteSeries(
            any(),
            deleteFiles: false,
            addExclusion: scenario == 'exclusion',
          ),
        ).thenAnswer((inv) => write(inv.positionalArguments.first as int));
        List<MediaFile> fileList(int id) => id != failedId
            ? [fileA]
            : !secondFailed
            ? [fileA, fileB]
            : scenario == 'new-file'
            ? [fileB, fileNew]
            : [fileB];
        when(() => mr.getMovieFiles(any())).thenAnswer((inv) async {
          if (scenario == 'delete-files' && secondFailed) {
            await verificationGate.future;
          }
          return fileList(inv.positionalArguments.first as int);
        });
        when(() => sr.getSeriesFiles(any())).thenAnswer((inv) async {
          if (scenario == 'delete-files' && secondFailed) {
            await verificationGate.future;
          }
          return fileList(inv.positionalArguments.first as int);
        });
        when(() => mr.deleteMovieFiles(any())).thenAnswer((inv) async {
          await write(inv.positionalArguments.first as int);
          return 1;
        });
        when(() => sr.deleteSeriesFiles(any())).thenAnswer((inv) async {
          await write(inv.positionalArguments.first as int);
          return 1;
        });
        when(() => mr.deleteMovieFile(any())).thenAnswer((inv) async {
          singleFileWrites.add(inv.positionalArguments.first as int);
          await retryGate.future;
        });
        when(() => sr.deleteSeriesFile(any())).thenAnswer((inv) async {
          singleFileWrites.add(inv.positionalArguments.first as int);
          await retryGate.future;
        });
        if (networkScenario) {
          when(mrAlt.getMovies).thenAnswer((_) async => ms);
          when(srAlt.getSeries).thenAnswer((_) async => ss);
          when(() => mrAlt.getMovie(any())).thenAnswer(
            (inv) async => ms.firstWhere(
              (item) => item.id == inv.positionalArguments.first,
            ),
          );
          when(() => srAlt.getSeriesById(any())).thenAnswer(
            (inv) async => ss.firstWhere(
              (item) => item.id == inv.positionalArguments.first,
            ),
          );
          when(
            () => mrAlt.getMovieFiles(any()),
          ).thenAnswer((_) async => [fileA]);
          when(
            () => srAlt.getSeriesFiles(any()),
          ).thenAnswer((_) async => [fileA]);
          Future<void> alternateWrite(int id) async {
            writes.add(id);
            alternateWrites.add(id);
          }

          when(() => mrAlt.updateMovie(any())).thenAnswer((inv) async {
            final item = inv.positionalArguments.first as Movie;
            await alternateWrite(item.id);
            return item;
          });
          when(() => srAlt.updateSeries(any())).thenAnswer((inv) async {
            final item = inv.positionalArguments.first as Series;
            await alternateWrite(item.id);
            return item;
          });
          when(
            () => mrAlt.deleteMovie(
              any(),
              deleteFiles: false,
              addExclusion: false,
            ),
          ).thenAnswer(
            (inv) => alternateWrite(inv.positionalArguments.first as int),
          );
          when(
            () => srAlt.deleteSeries(
              any(),
              deleteFiles: false,
              addExclusion: false,
            ),
          ).thenAnswer(
            (inv) => alternateWrite(inv.positionalArguments.first as int),
          );
          when(() => mrAlt.deleteMovieFiles(any())).thenAnswer((inv) async {
            await alternateWrite(inv.positionalArguments.first as int);
            return 1;
          });
          when(() => srAlt.deleteSeriesFiles(any())).thenAnswer((inv) async {
            await alternateWrite(inv.positionalArguments.first as int);
            return 1;
          });
        }
        await tester.pumpWidget(
          RepaintBoundary(
            key: retryEvidenceCapture,
            child: ProviderScope(
              overrides: [
                instancesProvider.overrideWith(() => instances),
                movieRepositoryProvider.overrideWith((ref) {
                  final active = ref.watch(currentRadarrInstanceProvider);
                  return networkScenario &&
                          active?.activeUrl == _radarr.alternativeUrl
                      ? mrAlt
                      : mr;
                }),
                seriesRepositoryProvider.overrideWith((ref) {
                  final active = ref.watch(currentSonarrInstanceProvider);
                  return networkScenario &&
                          active?.activeUrl == _sonarr.alternativeUrl
                      ? srAlt
                      : sr;
                }),
              ],
              child: MaterialApp(
                theme: ThemeData(
                  fontFamily: retryEvidenceDirectory.isNotEmpty
                      ? 'Roboto'
                      : null,
                  colorSchemeSeed: Colors.blueGrey,
                  useMaterial3: true,
                ),
                debugShowCheckedModeBanner: false,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
                home: movies ? const MoviesScreen() : const SeriesScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cards = find.byType(movies ? MovieCard : SeriesCard);
        expect(cards, findsNWidgets(3));
        final selectedOrder = cards
            .evaluate()
            .map(
              (element) => movies
                  ? (element.widget as MovieCard).movie.id
                  : (element.widget as SeriesCard).series.id,
            )
            .toList();
        final firstId = selectedOrder.first;
        failedId = selectedOrder[1];
        await tester.longPress(cards.first);
        await tester.pumpAndSettle();
        await tester.tap(cards.at(1));
        await tester.tap(cards.at(2));
        await tester.pumpAndSettle();
        if ([
              'delete',
              'network-delete',
              'network-delete-files',
              'delete-files',
              'new-file',
              'exclusion',
              'initial-target-change',
            ].contains(scenario) ||
            catalogScenario) {
          await tester.tap(find.text('Delete'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(
              ListTile,
              [
                    'delete-files',
                    'network-delete-files',
                    'new-file',
                    'initial-target-change',
                  ].contains(scenario)
                  ? 'Delete files'
                  : 'Delete',
            ),
          );
          await tester.pumpAndSettle();
          if (scenario == 'exclusion') {
            await tester.tap(find.byType(Checkbox));
            await tester.pumpAndSettle();
          }
          if (scenario == 'initial-target-change') {
            instances.replace(
              (movies ? _radarr : _sonarr).copyWith(
                url: 'http://different.invalid',
              ),
            );
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('Confirm'));
        } else {
          await tester.tap(find.text('Unmonitor'));
        }
        await tester.pumpAndSettle();
        if (networkScenario) {
          expect(writes, selectedOrder);
          expect(alternateWrites, selectedOrder.skip(1).toList());
          expect(find.text('3 of 3 processed'), findsOneWidget);
          expect(find.text('3 succeeded · 0 failed'), findsOneWidget);
          expect(find.text('Retry failed items'), findsNothing);
          await captureRetryEvidence(
            tester,
            '${movies ? 'movies' : 'series'}-$scenario-complete',
          );
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          return;
        }
        if (scenario == 'initial-target-change') {
          expect(writes, isEmpty);
          expect(singleFileWrites, isEmpty);
          expect(
            find.textContaining('The original server changed.'),
            findsOneWidget,
          );
          expect(find.text('Retry failed items'), findsNothing);
          await captureRetryEvidence(
            tester,
            '${movies ? 'movies' : 'series'}-$scenario-blocked',
          );
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          return;
        }
        expect(writes, [firstId, failedId]);
        expect(find.text('1 succeeded · 1 failed'), findsOneWidget);
        expect(find.text('Not attempted'), findsOneWidget);
        final prefix = '${movies ? 'movies' : 'series'}-$scenario';
        await captureRetryEvidence(tester, '$prefix-partial');
        if (scenario == 'exclusion') {
          expect(find.text('Retry failed items'), findsNothing);
          expect(
            find.textContaining('Verify the current server state'),
            findsOneWidget,
          );
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          expect(writes, [firstId, failedId]);
          return;
        }
        expect(find.text('Retry failed items'), findsOneWidget);
        if ([
          'instance-changed',
          'credentials-changed',
          'alternate-config-changed',
        ].contains(scenario)) {
          final instance = movies ? _radarr : _sonarr;
          instances.replace(switch (scenario) {
            'credentials-changed' => instance.copyWith(
              apiKey: 'changed-fixture',
            ),
            'alternate-config-changed' => instance.copyWith(
              alternativeUrl: 'http://different-alt.invalid',
            ),
            _ => instance.copyWith(url: 'http://different.invalid'),
          });
        }
        await tester.tap(find.text('Retry failed items'));
        if (scenario == 'delete-files') {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('Checking current server state…'), findsOneWidget);
          await captureRetryEvidence(tester, '$prefix-verifying');
          verificationGate.complete();
        }
        await tester.pumpAndSettle();
        if (catalogScenario) {
          if (scenario == 'catalog-absent-after-confirm') {
            expect(find.text('Confirm'), findsOneWidget);
            await tester.tap(find.text('Confirm'));
            await tester.pumpAndSettle();
          }
          expect(writes, [firstId, failedId]);
          expect(singleFileWrites, isEmpty);
          expect(freshReads, everyElement(failedId));
          if (scenario == 'catalog-generic-error') {
            expect(verificationReads, 0);
          } else {
            expect(verificationReads, greaterThanOrEqualTo(1));
          }
          final absent = [
            'catalog-absent',
            'catalog-absent-after-confirm',
          ].contains(scenario);
          expect(
            find.text(
              absent
                  ? 'The original item is no longer in the catalog; nothing was retried.'
                  : 'The original target or items changed, or their state could not be verified. Nothing was retried.',
            ),
            findsOneWidget,
          );
          expect(find.text('Retry failed items'), findsNothing);
          if (absent) {
            final remainingCards = find.byType(movies ? MovieCard : SeriesCard);
            final remainingIds = remainingCards
                .evaluate()
                .map(
                  (element) => movies
                      ? (element.widget as MovieCard).movie.id
                      : (element.widget as SeriesCard).series.id,
                )
                .toList();
            expect(remainingIds, hasLength(1));
            expect(remainingIds, isNot(contains(failedId)));
            expect(remainingIds, isNot(contains(firstId)));
          }
          expect(find.text('Not attempted'), findsOneWidget);
          expect(
            find.text(
              absent ? '2 succeeded · 0 failed' : '1 succeeded · 1 failed',
            ),
            findsOneWidget,
          );
          await captureRetryEvidence(tester, '$prefix-verification-result');
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          return;
        }
        if ([
          'already-applied',
          'instance-changed',
          'credentials-changed',
          'alternate-config-changed',
          'new-file',
        ].contains(scenario)) {
          expect(writes, [firstId, failedId]);
          expect(singleFileWrites, isEmpty);
          expect(
            find.text(
              scenario == 'already-applied'
                  ? 'Already completed or no longer pending; nothing was retried.'
                  : 'The original target or items changed, or their state could not be verified. Nothing was retried.',
            ),
            findsOneWidget,
          );
          expect(find.text('Not attempted'), findsOneWidget);
          expect(
            find.text(
              scenario == 'already-applied'
                  ? '2 succeeded · 0 failed'
                  : '1 succeeded · 1 failed',
            ),
            findsOneWidget,
          );
          await captureRetryEvidence(tester, '$prefix-blocked');
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          return;
        }
        if (['delete', 'delete-files'].contains(scenario)) {
          expect(find.text('Confirm'), findsOneWidget);
          await captureRetryEvidence(tester, '$prefix-confirm');
          await tester.tap(find.text('Confirm'));
          await tester.pumpAndSettle();
        }
        expect(find.text('1 of 3 processed'), findsOneWidget);
        expect(find.text('Not attempted'), findsOneWidget);
        await captureRetryEvidence(tester, '$prefix-running');
        retryGate.complete();
        await tester.pumpAndSettle();
        expect(find.text('2 of 3 processed'), findsOneWidget);
        expect(find.text('2 succeeded · 0 failed'), findsOneWidget);
        expect(find.text('Not attempted'), findsOneWidget);
        expect(
          find.text(
            movies
                ? ms.firstWhere((item) => item.id == selectedOrder[2]).title
                : ss.firstWhere((item) => item.id == selectedOrder[2]).title,
          ),
          findsWidgets,
        );
        if (scenario == 'delete-files') {
          expect(writes, [firstId, failedId]);
          expect(singleFileWrites, [20]);
          expect(
            find.textContaining(
              'Confirmed file deletions: 2. Earlier failed requests',
            ),
            findsOneWidget,
          );
        } else {
          expect(writes, [firstId, failedId, failedId]);
          expect(freshReads, everyElement(failedId));
        }
        await captureRetryEvidence(tester, '$prefix-success');
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsWidgets);
        final remainingSelection = cards.evaluate().where(
          (element) => movies
              ? (element.widget as MovieCard).isSelected
              : (element.widget as SeriesCard).isSelected,
        );
        expect(remainingSelection, hasLength(1));
        expect(
          movies
              ? (remainingSelection.single.widget as MovieCard).movie.id
              : (remainingSelection.single.widget as SeriesCard).series.id,
          selectedOrder[2],
        );
        await captureRetryEvidence(tester, '$prefix-selection');
      });
    }
  }
}
