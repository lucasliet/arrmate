import 'dart:async';

import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/providers/jellyfin_import_provider.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/providers/jellyfin_import_state.dart';
import 'package:arrmate/presentation/screens/movies/providers/movies_provider.dart';
import 'package:arrmate/presentation/screens/series/providers/series_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jellyfin_import_fixtures.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('episode version preflight', () {
    const series = JellyfinItem(
      id: 'series',
      path: '/library/Title',
      providerIds: {'tmdb': '1'},
    );
    const episode = JellyfinItem(
      id: 'ep1',
      path: '/library/Title/s01e01.mkv',
      parentIndexNumber: 1,
      indexNumber: 1,
      mediaSources: [
        JellyfinMediaSource(id: 'hd', path: '/library/Title/s01e01.mkv'),
      ],
    );
    test(
      'rejects alternate episode sources before submitting the title',
      () async {
        final catalog = FakeCatalog();
        final source = FakeJellyfin([series])
          ..episodes = [
            const JellyfinItem(
              id: 'ep1',
              path: '/library/Title/s01e01.mkv',
              mediaSources: [
                JellyfinMediaSource(
                  id: 'hd',
                  path: '/library/Title/s01e01.mkv',
                ),
                JellyfinMediaSource(
                  id: '4k',
                  path: '/library/Title/s01e01-4k.mkv',
                ),
              ],
            ),
          ];
        final h = _Harness(JellyfinImportType.series, source, catalog);
        await h.settle();
        h.notifier.selectAll(true);
        await h.notifier.start(testImportOptions);
        expect(catalog.sentIds, isEmpty);
        expect(
          h.state.run?.results['series']?.error,
          JellyfinLinkFailure.multipleVersions,
        );
      },
    );
    test('rejects distinct files listed as the same episode', () async {
      final catalog = FakeCatalog();
      final source = FakeJellyfin([series])
        ..episodes = [
          episode,
          const JellyfinItem(
            id: 'ep1-4k',
            path: '/library/Title/s01e01-4k.mkv',
            parentIndexNumber: 1,
            indexNumber: 1,
          ),
        ];
      final h = _Harness(JellyfinImportType.series, source, catalog);
      await h.settle();
      h.notifier.selectAll(true);
      await h.notifier.start(testImportOptions);
      expect(catalog.sentIds, isEmpty);
      expect(
        h.state.run?.results['series']?.error,
        JellyfinLinkFailure.multipleVersions,
      );
    });
    test('allows repeated source path and distinct episodes', () async {
      final catalog = FakeCatalog();
      final source = FakeJellyfin([series])
        ..episodes = [
          episode,
          const JellyfinItem(
            id: 'ep2',
            path: '/library/Title/s01e02.mkv',
            parentIndexNumber: 1,
            indexNumber: 2,
          ),
        ];
      final h = _Harness(JellyfinImportType.series, source, catalog);
      await h.settle();
      h.notifier.selectAll(true);
      await h.notifier.start(testImportOptions);
      expect(catalog.sentIds, [1]);
      expect(h.state.run?.addedCount, 1);
    });
  });

  for (final type in JellyfinImportType.values) {
    group(type.name, () {
      test('should read the library page by page, in order', () async {
        final jellyfin = FakeJellyfin([
          for (var id = 1; id <= 5; id++) testImportItem(id),
        ]);
        final harness = _Harness(type, jellyfin, FakeCatalog({3}));
        final scannedCounts = <int>[];
        harness.container.listen(
          jellyfinImportProvider(type).select((state) => state.scannedCount),
          (_, next) => scannedCounts.add(next),
        );

        await harness.settle();

        expect(jellyfin.requestedIndexes, [0, 2, 4]);
        expect(scannedCounts, [2, 4, 5]);
        expect(harness.state.isScanComplete, isTrue);
        expect(harness.state.existingCount, 1);
        expect(harness.candidateIds, ['item-1', 'item-2', 'item-4', 'item-5']);
      });

      test('should go on from the page that failed', () async {
        final jellyfin = FakeJellyfin([
          for (var id = 1; id <= 4; id++) testImportItem(id),
        ], failsAt: 2);
        final harness = _Harness(type, jellyfin, FakeCatalog());
        await harness.settle();
        expect(harness.state.scanError, isA<StateError>());
        expect(harness.candidateIds, ['item-1', 'item-2']);

        await harness.notifier.scan();

        expect(jellyfin.requestedIndexes, [0, 2, 2]);
        expect(harness.state.isScanComplete, isTrue);
        expect(harness.candidateIds, hasLength(4));
      });

      test('should not take an early empty page for the end', () async {
        final jellyfin = _library(3)..emptyAt = 2;
        final harness = _Harness(type, jellyfin, FakeCatalog());
        await harness.settle();
        harness.notifier.toggle('item-1');

        expect(harness.state.scanError, isA<UnexpectedResponseError>());
        expect(harness.state.isScanComplete, isFalse);

        await harness.notifier.scan();

        expect(jellyfin.requestedIndexes, [0, 2, 2]);
        expect(harness.state.isScanComplete, isTrue);
        expect(harness.state.selectedIds, {'item-1'});
        expect(harness.candidateIds, hasLength(3));
      });

      test('should accept an empty library', () async {
        final harness = _Harness(type, _library(0), FakeCatalog());

        await harness.settle();

        expect(harness.state.isScanComplete, isTrue);
        expect(harness.candidateIds, isEmpty);
      });

      test('should import only the selection, in the library order', () async {
        final catalog = FakeCatalog();
        final harness = _Harness(type, _library(4), catalog);
        await harness.settle();
        harness.notifier
          ..toggle('item-3')
          ..toggle('item-1')
          ..toggle('item-2')
          ..toggle('item-2');

        await harness.notifier.start(testImportOptions);

        expect(catalog.sentIds, [1, 3]);
        expect(catalog.sentOptions, everyElement(testImportOptions));
        expect(harness.state.run?.addedCount, 2);
        expect(harness.state.run?.isRunning, isFalse);
      });

      test('should go on after a failure and keep its reason', () async {
        final error = StateError('disk full');
        final catalog = FakeCatalog()..failures[2] = error;
        final harness = _Harness(type, _library(3), catalog);
        await harness.settle();
        harness.notifier.selectAll(true);

        await harness.notifier.start(testImportOptions);

        final run = harness.state.run!;
        expect(catalog.sentIds, [1, 2, 3]);
        expect(run.addedCount, 2);
        expect(run.failedItems.single.id, 'item-2');
        expect(run.results['item-2']?.error, error);
      });

      test('should retry only the failures, with the same options', () async {
        const options = JellyfinImportOptions(
          qualityProfileId: 7,
          rootFolderPath: '/other',
          monitored: true,
        );
        final catalog = FakeCatalog()..failures[2] = StateError('timeout');
        final harness = _Harness(type, _library(3), catalog);
        await harness.settle();
        harness.notifier.selectAll(true);
        await harness.notifier.start(options);
        catalog.failures.clear();

        await harness.notifier.retryFailed();

        expect(catalog.sentIds, [1, 2, 3, 2]);
        expect(catalog.sentOptions, everyElement(options));
        expect(harness.state.run?.addedCount, 3);
        expect(harness.state.run?.failedItems, isEmpty);
      });

      test('should not send again an item added before the error', () async {
        final catalog = FakeCatalog()..failures[1] = StateError('timeout');
        var loads = 0;
        final harness = _Harness(
          type,
          _library(1),
          catalog,
          onLibraryLoad: () => loads++,
        );
        harness.container.listen(
          type == JellyfinImportType.movie ? moviesProvider : seriesProvider,
          (_, _) {},
        );
        await harness.settle();
        harness.notifier.selectAll(true);
        await harness.notifier.start(testImportOptions);
        catalog.tmdbIds.add(1);

        await harness.notifier.retryFailed();
        await harness.settle();

        expect(loads, 2);
        expect(catalog.sentIds, [1]);
        expect(harness.state.run?.existingCount, 1);
        expect(harness.state.run?.failedItems, isEmpty);
      });

      test('should leave only what is missing after the summary', () async {
        final catalog = FakeCatalog()..failures[2] = StateError('timeout');
        final harness = _Harness(type, _library(3), catalog);
        await harness.settle();
        harness.notifier
          ..toggle('item-1')
          ..toggle('item-2');
        await harness.notifier.start(testImportOptions);

        harness.notifier.finish();

        expect(harness.state.run, isNull);
        expect(harness.candidateIds, ['item-2', 'item-3']);
        expect(harness.state.selectedIds, {'item-2'});
        expect(harness.state.existingCount, 1);
      });

      test('should reload the library when something was added', () async {
        var loads = 0;
        final harness = _Harness(
          type,
          _library(1),
          FakeCatalog(),
          onLibraryLoad: () => loads++,
        );
        harness.container.listen(
          type == JellyfinImportType.movie ? moviesProvider : seriesProvider,
          (_, _) {},
        );
        await harness.settle();
        harness.notifier.selectAll(true);

        await harness.notifier.start(testImportOptions);
        await harness.settle();

        expect(loads, 2);
      });

      test('should keep the import and its summary off screen', () async {
        final gate = Completer<void>();
        final catalog = FakeCatalog()..beforeAdd = () => gate.future;
        final harness = _Harness(type, _library(2), catalog);
        await harness.settle();
        harness.notifier.selectAll(true);
        final import = harness.notifier.start(testImportOptions);

        harness.leaveScreen();
        await harness.settle();
        gate.complete();
        await import;
        await harness.settle();

        expect(catalog.sentIds, [1, 2]);
        expect(harness.state.run?.addedCount, 2);
      });

      test('should start over when another instance is selected', () async {
        final jellyfin = _library(2);
        final harness = _Harness(
          type,
          jellyfin,
          FakeCatalog(),
          instances: _twoTargets(type),
        );
        await harness.settle();
        harness.notifier.selectAll(true);

        await harness.select(type.target, 'second');

        expect(jellyfin.requestedIndexes, [0, 0]);
        expect(harness.state.selectedIds, isEmpty);
        expect(harness.candidateIds, hasLength(2));
      });

      test('should end the import before changing instance', () async {
        final gate = Completer<void>();
        final catalog = FakeCatalog()..beforeAdd = () => gate.future;
        final secondCatalog = FakeCatalog();
        final jellyfin = _library(3);
        final harness = _Harness(
          type,
          jellyfin,
          catalog,
          otherCatalogs: {'second': secondCatalog},
          instances: _twoTargets(type),
        );
        await harness.settle();
        harness.notifier
          ..toggle('item-1')
          ..toggle('item-2');
        final import = harness.notifier.start(testImportOptions);

        await harness.select(type.target, 'second');
        gate.complete();
        await import;

        expect(catalog.sentIds, [1, 2]);
        expect(harness.state.run?.addedCount, 2);

        harness.notifier.finish();
        await harness.settle();

        expect(jellyfin.requestedIndexes, [0, 2, 0, 2]);
        expect(harness.candidateIds, hasLength(3));
        expect(secondCatalog.sentIds, isEmpty);
      });

      test('should retry on the instance of the import', () async {
        final catalog = FakeCatalog()..failures[1] = StateError('timeout');
        final secondCatalog = FakeCatalog();
        final harness = _Harness(
          type,
          _library(1),
          catalog,
          otherCatalogs: {'second': secondCatalog},
          instances: _twoTargets(type),
        );
        await harness.settle();
        harness.notifier.selectAll(true);
        await harness.notifier.start(testImportOptions);
        await harness.select(type.target, 'second');
        catalog.failures.clear();

        await harness.notifier.retryFailed();

        expect(harness.state.run?.target.id, type.target.name);
        expect(catalog.sentIds, [1, 1]);
        expect(secondCatalog.sentIds, isEmpty);
      });

      test('should not retry on an instance that was removed', () async {
        final catalog = FakeCatalog()..failures[1] = StateError('timeout');
        final harness = _Harness(
          type,
          _library(1),
          catalog,
          instances: _twoTargets(type),
        );
        await harness.settle();
        harness.notifier.selectAll(true);
        await harness.notifier.start(testImportOptions);
        await harness.remove(type.target.name);

        await harness.notifier.retryFailed();

        expect(catalog.sentIds, [1]);
        expect(harness.state.run?.isRunning, isFalse);
        expect(harness.state.run?.failedItems, hasLength(1));
      });
    });
  }

  test('should not scan without a Jellyfin instance', () async {
    final jellyfin = _library(1);
    final harness = _Harness(
      JellyfinImportType.movie,
      jellyfin,
      FakeCatalog(),
      instances: [testImportInstances.first],
    );

    await harness.settle();

    expect(jellyfin.requestedIndexes, isEmpty);
    expect(harness.state.isScanning, isFalse);
  });
}

List<Instance> _twoTargets(JellyfinImportType type) => [
  ...testImportInstances,
  testImportInstance('second', type.target),
];

FakeJellyfin _library(int count) =>
    FakeJellyfin([for (var id = 1; id <= count; id++) testImportItem(id)]);

class _Harness {
  final JellyfinImportType type;
  final ProviderContainer container;
  late final ProviderSubscription<JellyfinImportState> _screen;

  _Harness(
    this.type,
    FakeJellyfin jellyfin,
    FakeCatalog catalog, {
    Map<String, FakeCatalog> otherCatalogs = const {},
    List<Instance>? instances,
    void Function()? onLibraryLoad,
  }) : container = ProviderContainer(
         overrides: importOverrides(
           jellyfin: jellyfin,
           catalog: catalog,
           otherCatalogs: otherCatalogs,
           instances: instances,
           onLibraryLoad: onLibraryLoad,
         ),
       ) {
    addTearDown(container.dispose);
    _screen = container.listen(jellyfinImportProvider(type), (_, _) {});
  }

  JellyfinImportState get state => container.read(jellyfinImportProvider(type));

  JellyfinImportNotifier get notifier =>
      container.read(jellyfinImportProvider(type).notifier);

  List<String> get candidateIds =>
      state.candidates.map((candidate) => candidate.id).toList();

  void leaveScreen() => _screen.close();

  Future<void> select(InstanceType type, String id) async {
    await container.read(instancesProvider.notifier).selectInstance(type, id);
    await settle();
  }

  Future<void> remove(String id) async {
    (container.read(instancesProvider.notifier) as FakeInstancesNotifier)
        .remove(id);
    await settle();
  }

  Future<void> settle() => pumpEventQueue();
}
