import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:arrmate/core/services/in_app_notification_service.dart';
import 'package:arrmate/core/services/purge_service.dart';
import 'package:arrmate/data/api/qbittorrent_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/models/notification/app_notification.dart';
import 'package:arrmate/domain/repositories/repositories.dart';

class MockMovieRepository extends Mock implements MovieRepository {}

class MockSeriesRepository extends Mock implements SeriesRepository {}

class MockQBittorrentService extends Mock implements QBittorrentService {}

class MockInAppNotificationService extends Mock
    implements InAppNotificationService {}

PurgeService _service({
  required MockMovieRepository movieRepo,
  MockSeriesRepository? seriesRepo,
  MockQBittorrentService? qb,
  MockInAppNotificationService? notifications,
}) {
  return PurgeService(
    movieRepositoryFactory: () => movieRepo,
    seriesRepositoryFactory: () => seriesRepo ?? MockSeriesRepository(),
    qbittorrentServiceFactory: () => qb,
    inAppNotificationServiceFactory: () => notifications,
  );
}

/// Builds a [HistoryEvent] from a minimal JSON map.
///
/// [downloadId] is placed at the top level of the JSON to match the shape
/// returned by the Radarr/Sonarr history API (it is a top-level resource
/// field, not an entry inside `data`).
HistoryEvent _historyEvent({
  required String eventType,
  required int movieId,
  int? seriesId,
  int? episodeId,
  String? downloadId,
  Map<String, dynamic>? data,
}) {
  final now = DateTime(2024, 1, 1).toIso8601String();
  return HistoryEvent.fromJson({
    'id': 1,
    'eventType': eventType,
    'date': now,
    'movieId': movieId,
    'seriesId': ?seriesId,
    'episodeId': ?episodeId,
    'downloadId': ?downloadId,
    'quality': {
      'quality': {'id': 1, 'name': 'HD'},
    },
    'data': ?data,
  });
}

/// Builds a [QueueItem] from a minimal JSON map.
QueueItem _queueItem({
  required int id,
  int? movieId,
  int? seriesId,
  String? downloadId,
}) {
  return QueueItem.fromJson({
    'id': id,
    'movieId': ?movieId,
    'seriesId': ?seriesId,
    'title': 'Test Item',
    'protocol': 'torrent',
    'sizeleft': 0,
    'status': 'queued',
    'downloadId': ?downloadId,
  });
}

/// Builds a [MediaFile] from a minimal JSON map.
MediaFile _mediaFile({required int id}) {
  return MediaFile.fromJson({
    'id': id,
    'relativePath': 'Movie.mkv',
    'path': '/movies/Movie.mkv',
    'size': 1024,
    'dateAdded': DateTime(2024, 1, 1).toIso8601String(),
  });
}

/// Builds a [Torrent] from a minimal JSON map.
Torrent _torrent({
  required String hash,
  required String name,
  String savePath = '/downloads',
  int seedingTime = 0,
  int completionOn = 0,
}) {
  return Torrent.fromJson({
    'hash': hash,
    'name': name,
    'size': 1024,
    'progress': 1.0,
    'dlspeed': 0,
    'upspeed': 0,
    'eta': -1,
    'ratio': 1.0,
    'state': 'pausedUP',
    'save_path': savePath,
    'tags': '',
    'seeding_time': seedingTime,
    'completion_on': completionOn,
  });
}

void main() {
  group('isBelowSeedingThreshold', () {
    test('never flags a torrent when the minimum is 0', () {
      // Given
      final justAdded = _torrent(hash: 'a', name: 'a', seedingTime: 0);

      // When
      final flagged = isBelowSeedingThreshold(justAdded, 0);

      // Then
      expect(flagged, isFalse);
    });

    test('flags a torrent that seeded for less than the minimum', () {
      // Given
      final justAdded = _torrent(hash: 'a', name: 'a', seedingTime: 0);

      // When
      final flagged = isBelowSeedingThreshold(justAdded, 86400);

      // Then
      expect(flagged, isTrue);
    });
  });

  group('isKeptBySeedingChoice', () {
    final young = _torrent(hash: 'a', name: 'a', seedingTime: 600);
    final old = _torrent(hash: 'b', name: 'b', seedingTime: 7200);

    test('keeps what has not seeded long enough under Keep seeding', () {
      expect(
        isKeptBySeedingChoice(young, SeedingAction.keepBelowThreshold, 3600),
        isTrue,
      );
      expect(
        isKeptBySeedingChoice(old, SeedingAction.keepBelowThreshold, 3600),
        isFalse,
      );
    });

    test('keeps nothing under Delete all', () {
      expect(
        isKeptBySeedingChoice(young, SeedingAction.deleteAll, 3600),
        isFalse,
      );
    });

    test('keeps nothing when the minimum is off', () {
      expect(
        isKeptBySeedingChoice(young, SeedingAction.keepBelowThreshold, 0),
        isFalse,
      );
    });
  });

  group('PurgeService', () {
    test(
      'purgeMovie collects hashes from grabbed+imported history, removes queue, '
      'deletes movie with files, and deletes source torrents by hash',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        final history = [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 7,
            downloadId: 'HASHAAA111',
          ),
          _historyEvent(
            eventType: 'downloadFolderImported',
            movieId: 7,
            downloadId: 'HASHAAA111',
          ),
          // Unknown events should be ignored.
          _historyEvent(
            eventType: 'downloadIgnored',
            movieId: 7,
            downloadId: 'HASHIGNORED',
          ),
        ];
        final queue = QueueItems(
          page: 1,
          pageSize: 20,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 1,
          records: [_queueItem(id: 50, movieId: 7, downloadId: 'HASHBBB222')],
        );

        when(
          () => movieRepo.getMovieHistory(7),
        ).thenAnswer((_) async => history);
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer((_) async => queue);
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(() => movieRepo.getMovieFiles(7)).thenAnswer(
          (_) async => [
            _mediaFile(id: 1),
            _mediaFile(id: 2),
            _mediaFile(id: 3),
          ],
        );
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(hash: 'HASHAAA111', name: 'Inception.2010.1080p.mkv'),
            _torrent(hash: 'HASHBBB222', name: 'Inception.2010.720p.mkv'),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final service = _service(movieRepo: movieRepo, qb: qb);
        final result = await service.purgeMovieWithAction(7);

        expect(result.catalogDeleted, 1);
        expect(result.queueItemsRemoved, 1);
        expect(result.mediaFilesDeleted, 3);
        expect(result.qbittorrentSkipped, false);
        expect(result.torrentHashesDeleted.length, 2);
        expect(
          result.torrentHashesDeleted,
          containsAll(['hashaaa111', 'hashbbb222']),
        );
        expect(result.crossSeedDuplicatesDeleted, isEmpty);

        verify(
          () => movieRepo.deleteQueueItem(
            50,
            removeFromClient: true,
            blocklist: false,
            skipRedownload: false,
          ),
        ).called(1);
        verify(
          () =>
              movieRepo.deleteMovie(7, deleteFiles: true, addExclusion: false),
        ).called(1);
        verifyNever(() => movieRepo.deleteMovieFile(any()));
        verify(() => qb.deleteTorrents(any(), deleteFiles: true)).called(1);
      },
    );

    test(
      'purgeMovie finds and deletes cross-seed duplicates by case-insensitive name match',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'SOURCEHASH001',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => movieRepo.getMovieFiles(7),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            // Source.
            _torrent(
              hash: 'SOURCEHASH001',
              name: 'The.Matrix.1999.1080p.BluRay.mkv',
            ),
            // Cross-seed dupe: same name, different hash, different case.
            _torrent(
              hash: 'DUPEHASH000AA',
              name: 'the.matrix.1999.1080p.bluray.mkv',
            ),
            // Not a dupe: different name.
            _torrent(hash: 'UNRELATED21', name: 'Other.Release.mkv'),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovieWithAction(7, approvedCrossSeedHashes: {'dupehash000aa'});

        expect(result.torrentHashesDeleted, ['sourcehash001']);
        expect(result.crossSeedDuplicatesDeleted, ['dupehash000aa']);
        verify(() => qb.deleteTorrents(any(), deleteFiles: true)).called(1);
      },
    );

    test(
      'purgeMovie skips qBittorrent steps when no instance is configured',
      () async {
        final movieRepo = MockMovieRepository();
        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'HASHAAA111',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => movieRepo.getMovieFiles(7),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        final qb = MockQBittorrentService();
        when(() => qb.getTorrents()).thenAnswer((_) async => []);
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: null,
        ).purgeMovieWithAction(7);

        expect(result.qbittorrentSkipped, true);
        expect(result.torrentHashesDeleted, isEmpty);
        expect(result.crossSeedDuplicatesDeleted, isEmpty);
        verifyNever(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        );
      },
    );

    test(
      'purgeMovie tolerates deleteQueueItem throwing and still proceeds',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer((_) async => []);
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 1,
            records: [_queueItem(id: 99, movieId: 7, downloadId: 'HASHXYZ000')],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenThrow(Exception('already gone'));
        when(() => movieRepo.getMovieFiles(7)).thenAnswer((_) async => []);
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [_torrent(hash: 'HASHXYZ000', name: 'release.mkv')],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovieWithAction(7);

        expect(result.queueItemsRemoved, 0);
        expect(result.catalogDeleted, 1);
        expect(result.torrentHashesDeleted, ['hashxyz000']);
      },
    );

    test('purgeSeries collects hashes across multiple episodes and deletes all '
        'source torrents', () async {
      final seriesRepo = MockSeriesRepository();
      final qb = MockQBittorrentService();

      when(() => seriesRepo.getSeriesHistory(42)).thenAnswer(
        (_) async => [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 0,
            seriesId: 42,
            downloadId: 'EP1HASH0AAA',
          ),
          _historyEvent(
            eventType: 'seriesFolderImported',
            movieId: 0,
            seriesId: 42,
            downloadId: 'EP1HASH0AAA',
          ),
          _historyEvent(
            eventType: 'grabbed',
            movieId: 0,
            seriesId: 42,
            downloadId: 'EP2HASH0BBB',
          ),
          _historyEvent(
            eventType: 'seriesFolderImported',
            movieId: 0,
            seriesId: 42,
            downloadId: 'EP3HASH0CCC',
          ),
        ],
      );
      when(
        () => seriesRepo.getQueue(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          sortKey: any(named: 'sortKey'),
          sortDirection: any(named: 'sortDirection'),
        ),
      ).thenAnswer(
        (_) async => QueueItems(
          page: 1,
          pageSize: 20,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 1,
          records: [
            _queueItem(id: 12, seriesId: 42, downloadId: 'EP4PENDINGHASH'),
          ],
        ),
      );
      when(
        () => seriesRepo.deleteQueueItem(
          any(),
          removeFromClient: any(named: 'removeFromClient'),
          blocklist: any(named: 'blocklist'),
          skipRedownload: any(named: 'skipRedownload'),
        ),
      ).thenAnswer((_) async {});
      when(() => seriesRepo.getSeriesFiles(42)).thenAnswer(
        (_) async => [for (var i = 1; i <= 10; i++) _mediaFile(id: i)],
      );
      when(
        () => seriesRepo.deleteSeries(
          any(),
          deleteFiles: any(named: 'deleteFiles'),
          addExclusion: any(named: 'addExclusion'),
        ),
      ).thenAnswer((_) async {});

      when(() => qb.getTorrents()).thenAnswer(
        (_) async => [
          _torrent(hash: 'EP1HASH0AAA', name: 'Show.S01E01.mkv'),
          _torrent(hash: 'EP2HASH0BBB', name: 'Show.S01E02.mkv'),
          _torrent(hash: 'EP3HASH0CCC', name: 'Show.S01E03.mkv'),
          _torrent(hash: 'EP4PENDINGHASH', name: 'Show.S01E04.mkv'),
        ],
      );
      when(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      ).thenAnswer((_) async {});

      final result = await _service(
        movieRepo: MockMovieRepository(),
        seriesRepo: seriesRepo,
        qb: qb,
      ).purgeSeriesWithAction(42);

      expect(result.catalogDeleted, 1);
      expect(result.mediaFilesDeleted, 10);
      expect(result.queueItemsRemoved, 1);
      expect(result.torrentHashesDeleted.length, 4);
      expect(
        result.torrentHashesDeleted,
        containsAll([
          'ep1hash0aaa',
          'ep2hash0bbb',
          'ep3hash0ccc',
          'ep4pendinghash',
        ]),
      );
      verifyNever(() => seriesRepo.deleteSeriesFile(any()));
    });

    test('purgeMovie dedupes the same hash appearing in history and queue '
        '(single torrent delete call)', () async {
      final movieRepo = MockMovieRepository();
      final qb = MockQBittorrentService();

      when(() => movieRepo.getMovieHistory(7)).thenAnswer(
        (_) async => [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 7,
            downloadId: 'SHAAREDHASH',
          ),
          _historyEvent(
            eventType: 'downloadFolderImported',
            movieId: 7,
            downloadId: 'SHAAREDHASH',
          ),
        ],
      );
      when(
        () => movieRepo.getQueue(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          sortKey: any(named: 'sortKey'),
          sortDirection: any(named: 'sortDirection'),
        ),
      ).thenAnswer(
        (_) async => QueueItems(
          page: 1,
          pageSize: 20,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 1,
          records: [_queueItem(id: 3, movieId: 7, downloadId: 'SHAAREDHASH')],
        ),
      );
      when(
        () => movieRepo.deleteQueueItem(
          any(),
          removeFromClient: any(named: 'removeFromClient'),
          blocklist: any(named: 'blocklist'),
          skipRedownload: any(named: 'skipRedownload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => movieRepo.getMovieFiles(7),
      ).thenAnswer((_) async => [_mediaFile(id: 1)]);
      when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
      when(
        () => movieRepo.deleteMovie(
          any(),
          deleteFiles: any(named: 'deleteFiles'),
          addExclusion: any(named: 'addExclusion'),
        ),
      ).thenAnswer((_) async {});

      when(() => qb.getTorrents()).thenAnswer(
        (_) async => [_torrent(hash: 'SHAAREDHASH', name: 'Inception.mkv')],
      );
      when(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      ).thenAnswer((_) async {});

      final result = await _service(
        movieRepo: movieRepo,
        qb: qb,
      ).purgeMovieWithAction(7);

      expect(result.torrentHashesDeleted, ['shaaredhash']);
      expect(result.crossSeedDuplicatesDeleted, isEmpty);

      // Single delete call even though the hash was seen in grabbed,
      // imported, and queue.
      verify(() => qb.deleteTorrents(any(), deleteFiles: true)).called(1);
    });

    test(
      'purgeMovie pages through the queue when items span multiple pages',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer((_) async => []);

        // Two pages: first page is full (pageSize=100), second page is the
        // last with our target item.
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer((inv) async {
          final page = inv.namedArguments[#page] as int;
          if (page == 1) {
            return QueueItems(
              page: 1,
              pageSize: 100,
              sortKey: 'timeleft',
              sortDirection: 'ascending',
              totalRecords: 101,
              records: List.generate(
                100,
                (_) => _queueItem(id: 0, movieId: 999, downloadId: 'OTHER'),
              ),
            );
          }
          return QueueItems(
            page: 2,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 101,
            records: [_queueItem(id: 88, movieId: 7, downloadId: 'PAGEDHASH')],
          );
        });
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(() => movieRepo.getMovieFiles(7)).thenAnswer((_) async => []);
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [_torrent(hash: 'PAGEDHASH', name: 'release.mkv')],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovieWithAction(7);

        // The item on page 2 was collected, its torrent deleted and queue
        // removal called exactly for id 88.
        expect(result.queueItemsRemoved, 1);
        expect(result.torrentHashesDeleted, ['pagedhash']);
        verify(
          () => movieRepo.deleteQueueItem(
            88,
            removeFromClient: true,
            blocklist: false,
            skipRedownload: false,
          ),
        ).called(1);
      },
    );

    test('previewMovie finds cross-seed candidates with matching names across '
        'different save paths', () async {
      final movieRepo = MockMovieRepository();
      final qb = MockQBittorrentService();

      when(() => movieRepo.getMovieHistory(7)).thenAnswer(
        (_) async => [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 7,
            downloadId: 'SOURCEHASH001',
          ),
        ],
      );
      when(
        () => movieRepo.getQueue(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          sortKey: any(named: 'sortKey'),
          sortDirection: any(named: 'sortDirection'),
        ),
      ).thenAnswer(
        (_) async => QueueItems(
          page: 1,
          pageSize: 100,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 0,
          records: const [],
        ),
      );
      when(
        () => movieRepo.deleteQueueItem(
          any(),
          removeFromClient: any(named: 'removeFromClient'),
          blocklist: any(named: 'blocklist'),
          skipRedownload: any(named: 'skipRedownload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => movieRepo.getMovieFiles(7),
      ).thenAnswer((_) async => [_mediaFile(id: 1)]);
      when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
      when(
        () => movieRepo.deleteMovie(
          any(),
          deleteFiles: any(named: 'deleteFiles'),
          addExclusion: any(named: 'addExclusion'),
        ),
      ).thenAnswer((_) async {});

      when(() => qb.getTorrents()).thenAnswer(
        (_) async => [
          _torrent(
            hash: 'SOURCEHASH001',
            name: 'The.Matrix.1999.1080p.BluRay.mkv',
            savePath: '/downloads/movies',
          ),
          // Same name but different savePath: must be proposed for approval.
          _torrent(
            hash: 'DUPEHASH000AA',
            name: 'the.matrix.1999.1080p.bluray.mkv',
            savePath: '/elsewhere/cross-seed',
          ),
          // Same name in the original path: also proposed for approval.
          _torrent(
            hash: 'REALDUPE0000',
            name: 'THE.MATRIX.1999.1080P.BLURAY.MKV',
            savePath: '/downloads/movies/',
          ),
        ],
      );
      when(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      ).thenAnswer((_) async {});

      final preview = await _service(
        movieRepo: movieRepo,
        qb: qb,
      ).previewMovie(7);

      expect(
        preview.crossSeedCandidates.map((torrent) => torrent.hash),
        containsAll(['DUPEHASH000AA', 'REALDUPE0000']),
      );
      verifyNever(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      );
    });

    test(
      'purgeMovie lets Radarr delete media files with the catalog',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'HASHAAA111',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});

        when(() => movieRepo.getMovieFiles(7)).thenAnswer(
          (_) async => [
            _mediaFile(id: 1),
            _mediaFile(id: 2),
            _mediaFile(id: 3),
          ],
        );
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [_torrent(hash: 'HASHAAA111', name: 'release.mkv')],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovieWithAction(7);

        expect(result.mediaFilesDeleted, 3);
        expect(result.catalogDeleted, 1);
        verifyNever(() => movieRepo.deleteMovieFile(any()));
      },
    );

    test('previewMovie resolves torrents without deleting anything '
        '(no movie, files, or torrent deletion occurs)', () async {
      final movieRepo = MockMovieRepository();
      final qb = MockQBittorrentService();

      when(() => movieRepo.getMovieHistory(7)).thenAnswer(
        (_) async => [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 7,
            downloadId: 'HASHAAA111',
          ),
        ],
      );
      when(
        () => movieRepo.getQueue(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          sortKey: any(named: 'sortKey'),
          sortDirection: any(named: 'sortDirection'),
        ),
      ).thenAnswer(
        (_) async => QueueItems(
          page: 1,
          pageSize: 20,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 0,
          records: const [],
        ),
      );
      when(() => qb.getTorrents()).thenAnswer(
        (_) async => [
          _torrent(
            hash: 'HASHAAA111',
            name: 'release.mkv',
            seedingTime: 25 * 86400,
          ),
        ],
      );
      when(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      ).thenAnswer((_) async {});

      final preview = await _service(
        movieRepo: movieRepo,
        qb: qb,
      ).previewMovie(7, minimumSeedingSeconds: 20 * 86400);

      expect(preview.qbittorrentSkipped, false);
      expect(preview.torrentsToDelete.length, 1);
      expect(preview.belowThreshold, isEmpty);

      verifyNever(() => movieRepo.deleteMovie(any()));
      verifyNever(() => movieRepo.deleteMovieFile(any()));
      verifyNever(
        () => qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
      );
    });

    test(
      'previewMovie flags below-threshold torrents by seeding time',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'YOUNGHASH001',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(
              hash: 'YOUNGHASH001',
              name: 'release.mkv',
              seedingTime: 5 * 86400,
            ),
          ],
        );

        final preview = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).previewMovie(7, minimumSeedingSeconds: 20 * 86400);

        expect(preview.torrentsToDelete.length, 1);
        expect(preview.belowThreshold.length, 1);
      },
    );

    test('previewMovie flags nothing when the minimum is 0', () async {
      // Given
      final movieRepo = MockMovieRepository();
      final qb = MockQBittorrentService();
      when(() => movieRepo.getMovieHistory(7)).thenAnswer(
        (_) async => [
          _historyEvent(
            eventType: 'grabbed',
            movieId: 7,
            downloadId: 'YOUNGHASH001',
          ),
        ],
      );
      when(
        () => movieRepo.getQueue(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          sortKey: any(named: 'sortKey'),
          sortDirection: any(named: 'sortDirection'),
        ),
      ).thenAnswer(
        (_) async => QueueItems(
          page: 1,
          pageSize: 20,
          sortKey: 'timeleft',
          sortDirection: 'ascending',
          totalRecords: 0,
          records: const [],
        ),
      );
      when(() => qb.getTorrents()).thenAnswer(
        (_) async => [
          _torrent(hash: 'YOUNGHASH001', name: 'release.mkv', seedingTime: 0),
        ],
      );

      // When
      final preview = await _service(
        movieRepo: movieRepo,
        qb: qb,
      ).previewMovie(7, minimumSeedingSeconds: 0);

      // Then
      expect(preview.torrentsToDelete.length, 1);
      expect(preview.belowThreshold, isEmpty);
    });

    test(
      'purgeMovies aggregates counts and hash lists across multiple movies',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(
          () => movieRepo.getMovieHistory(any()),
        ).thenAnswer((_) async => []);
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.getMovieFiles(any()),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(hash: 'HASHA', name: 'a.mkv'),
            _torrent(hash: 'HASHB', name: 'b.mkv'),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovies([1, 2]);

        expect(result.catalogDeleted, 2);
        expect(result.mediaFilesDeleted, 2);
      },
    );

    test(
      'purgeSeason collects hashes by episodeId and does not delete the series '
      'catalog',
      () async {
        final seriesRepo = MockSeriesRepository();
        final qb = MockQBittorrentService();

        when(() => seriesRepo.getSeriesHistory(42)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 0,
              seriesId: 42,
              downloadId: 'SEASONHASH01',
              episodeId: 100,
            ),
            // Different episode, not in our set → must be ignored.
            _historyEvent(
              eventType: 'grabbed',
              movieId: 0,
              seriesId: 42,
              downloadId: 'OTHERHASH002',
              episodeId: 999,
            ),
          ],
        );
        when(
          () => seriesRepo.deleteSeriesFiles(
            42,
            seasonNumber: any(named: 'seasonNumber'),
          ),
        ).thenAnswer((_) async => 5);
        when(
          () => seriesRepo.deleteSeries(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [_torrent(hash: 'SEASONHASH01', name: 'ep.mkv')],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: MockMovieRepository(),
          seriesRepo: seriesRepo,
          qb: qb,
        ).purgeSeason(42, 1, [100]);

        expect(result.catalogDeleted, 0);
        expect(result.mediaFilesDeleted, 5);
        expect(result.torrentHashesDeleted, ['seasonhash01']);
        verifyInOrder([
          () => qb.getTorrents(),
          () => seriesRepo.deleteSeriesFiles(42, seasonNumber: 1),
        ]);
        verifyNever(
          () => seriesRepo.deleteSeries(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        );
      },
    );

    test(
      'purgeSeason leaves the files when qBittorrent cannot be read',
      () async {
        final seriesRepo = MockSeriesRepository();
        final qb = MockQBittorrentService();
        when(() => seriesRepo.getSeriesHistory(42)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 0,
              seriesId: 42,
              downloadId: 'SEASONHASH01',
              episodeId: 100,
            ),
          ],
        );
        when(
          () => seriesRepo.deleteSeriesFiles(
            42,
            seasonNumber: any(named: 'seasonNumber'),
          ),
        ).thenAnswer((_) async => 5);
        when(() => qb.getTorrents()).thenThrow(StateError('qBittorrent down'));

        await expectLater(
          _service(
            movieRepo: MockMovieRepository(),
            seriesRepo: seriesRepo,
            qb: qb,
          ).purgeSeason(42, 1, [100]),
          throwsA(isA<StateError>()),
        );

        verifyNever(
          () => seriesRepo.deleteSeriesFiles(
            any(),
            seasonNumber: any(named: 'seasonNumber'),
          ),
        );
        verifyNever(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        );
      },
    );

    test(
      'purgeMovieWithAction with keepBelowThreshold skips young torrents but '
      'still deletes the movie catalog and files',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'YOUNGHASH001',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.getMovieFiles(7),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(
              hash: 'YOUNGHASH001',
              name: 'release.mkv',
              seedingTime: 5 * 86400,
            ),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(movieRepo: movieRepo, qb: qb)
            .purgeMovieWithAction(
              7,
              action: SeedingAction.keepBelowThreshold,
              minimumSeedingSeconds: 20 * 86400,
            );

        expect(result.catalogDeleted, 1);
        expect(result.mediaFilesDeleted, 1);
        expect(result.torrentHashesDeleted, isEmpty);
        verifyNever(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        );
      },
    );

    group('queued downloads under Keep seeding', () {
      late MockMovieRepository movieRepo;
      late MockSeriesRepository seriesRepo;
      late MockQBittorrentService qb;

      /// A movie 7 and a series 42 whose only download is still in the queue,
      /// backed by a torrent that seeded for 5 days.
      setUp(() {
        movieRepo = MockMovieRepository();
        seriesRepo = MockSeriesRepository();
        qb = MockQBittorrentService();
        when(() => movieRepo.getMovieHistory(7)).thenAnswer((_) async => []);
        when(() => seriesRepo.getSeriesHistory(42)).thenAnswer((_) async => []);
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 2,
            records: [
              _queueItem(id: 50, movieId: 7, downloadId: 'QUEUEDHASH'),
              _queueItem(id: 51, movieId: 7),
            ],
          ),
        );
        when(
          () => seriesRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 1,
            records: [
              _queueItem(id: 60, seriesId: 42, downloadId: 'QUEUEDHASH'),
            ],
          ),
        );
        when(() => movieRepo.getMovieFiles(7)).thenAnswer((_) async => []);
        when(() => seriesRepo.getSeriesFiles(42)).thenAnswer((_) async => []);
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => seriesRepo.deleteSeries(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => seriesRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(
              hash: 'QUEUEDHASH',
              name: 'Arrival.2016.1080p',
              seedingTime: 5 * 86400,
            ),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});
      });

      void verifyRemovedFromClient(
        DeleteQueueItem remove,
        int id,
        bool removeFromClient,
      ) {
        verify(
          () => remove(
            id,
            removeFromClient: removeFromClient,
            blocklist: false,
            skipRedownload: false,
          ),
        ).called(1);
      }

      test('a movie keeps the torrent behind its queue item', () async {
        final result = await _service(movieRepo: movieRepo, qb: qb)
            .purgeMovieWithAction(
              7,
              action: SeedingAction.keepBelowThreshold,
              minimumSeedingSeconds: 20 * 86400,
            );

        // The queue item goes, but Radarr is told to leave the download alone.
        expect(result.queueItemsRemoved, 2);
        expect(result.torrentHashesDeleted, isEmpty);
        verifyRemovedFromClient(movieRepo.deleteQueueItem, 50, false);
        verifyNever(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        );
      });

      test('an item without a download id is still removed from the client '
          'request as before', () async {
        await _service(movieRepo: movieRepo, qb: qb).purgeMovieWithAction(
          7,
          action: SeedingAction.keepBelowThreshold,
          minimumSeedingSeconds: 20 * 86400,
        );

        verifyRemovedFromClient(movieRepo.deleteQueueItem, 51, true);
      });

      test(
        'a movie under Delete all removes the download with the item',
        () async {
          final result = await _service(
            movieRepo: movieRepo,
            qb: qb,
          ).purgeMovieWithAction(7, minimumSeedingSeconds: 20 * 86400);

          expect(result.torrentHashesDeleted, ['queuedhash']);
          verifyRemovedFromClient(movieRepo.deleteQueueItem, 50, true);
        },
      );

      test('a torrent that seeded long enough is not kept', () async {
        await _service(movieRepo: movieRepo, qb: qb).purgeMovieWithAction(
          7,
          action: SeedingAction.keepBelowThreshold,
          minimumSeedingSeconds: 3 * 86400,
        );

        verifyRemovedFromClient(movieRepo.deleteQueueItem, 50, true);
      });

      test('the batch of movies keeps the torrents behind their queue '
          'items', () async {
        final result = await _service(movieRepo: movieRepo, qb: qb).purgeMovies(
          [7],
          action: SeedingAction.keepBelowThreshold,
          minimumSeedingSeconds: 20 * 86400,
        );

        expect(result.torrentHashesDeleted, isEmpty);
        verifyRemovedFromClient(movieRepo.deleteQueueItem, 50, false);
      });

      test('a series keeps the torrent behind its queue item', () async {
        final result =
            await _service(
              movieRepo: MockMovieRepository(),
              seriesRepo: seriesRepo,
              qb: qb,
            ).purgeSeriesWithAction(
              42,
              action: SeedingAction.keepBelowThreshold,
              minimumSeedingSeconds: 20 * 86400,
            );

        expect(result.queueItemsRemoved, 1);
        expect(result.torrentHashesDeleted, isEmpty);
        verifyRemovedFromClient(seriesRepo.deleteQueueItem, 60, false);
      });

      test('the catalog and queue are left untouched when qBittorrent cannot '
          'be read', () async {
        when(() => qb.getTorrents()).thenThrow(StateError('qBittorrent down'));

        await expectLater(
          _service(movieRepo: movieRepo, qb: qb).purgeMovieWithAction(
            7,
            action: SeedingAction.keepBelowThreshold,
            minimumSeedingSeconds: 20 * 86400,
          ),
          throwsA(isA<StateError>()),
        );

        verifyNever(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        );
        verifyNever(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        );
      });

      test('the batch of series keeps the torrents behind their queue '
          'items', () async {
        await _service(
          movieRepo: MockMovieRepository(),
          seriesRepo: seriesRepo,
          qb: qb,
        ).purgeSeriesList(
          [42],
          action: SeedingAction.keepBelowThreshold,
          minimumSeedingSeconds: 20 * 86400,
        );

        verifyRemovedFromClient(seriesRepo.deleteQueueItem, 60, false);
      });
    });

    test(
      'purgeMovie emits one in-app notification per deleted torrent, including cross-seed dupes',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();
        final notifications = MockInAppNotificationService();

        registerFallbackValue(
          AppNotification(
            id: 'fallback',
            title: 't',
            message: 'm',
            type: NotificationType.info,
            priority: NotificationPriority.medium,
            timestamp: DateTime(2024),
          ),
        );

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'SOURCEHASH001',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => movieRepo.getMovieFiles(7),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(
              hash: 'SOURCEHASH001',
              name: 'The.Matrix.1999.1080p.BluRay.mkv',
            ),
            _torrent(
              hash: 'DUPEHASH000AA',
              name: 'the.matrix.1999.1080p.bluray.mkv',
            ),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});
        when(
          () => notifications.addNotification(any()),
        ).thenAnswer((_) async {});

        await _service(
          movieRepo: movieRepo,
          qb: qb,
          notifications: notifications,
        ).purgeMovieWithAction(7, approvedCrossSeedHashes: {'dupehash000aa'});

        final captured = verify(
          () => notifications.addNotification(captureAny<AppNotification>()),
        ).captured;

        expect(captured.length, 2);
        for (final raw in captured) {
          final n = raw as AppNotification;
          expect(n.type, NotificationType.purged);
          expect(n.priority, NotificationPriority.medium);
          expect(n.metadata!['instanceType'], 'movie');
          expect(n.metadata!['instanceId'], 7);
          expect(n.metadata!['isCrossSeed'], isA<bool>());
          expect(n.metadata!.containsKey('hash'), isTrue);
          expect(n.metadata!.containsKey('size'), isTrue);
          expect(n.metadata!.containsKey('savePath'), isTrue);
        }
      },
    );

    test(
      'purgeMovie does not emit notifications when no notification service is configured',
      () async {
        final movieRepo = MockMovieRepository();
        final qb = MockQBittorrentService();

        when(() => movieRepo.getMovieHistory(7)).thenAnswer(
          (_) async => [
            _historyEvent(
              eventType: 'grabbed',
              movieId: 7,
              downloadId: 'HASHAAA111',
            ),
          ],
        );
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => movieRepo.getMovieFiles(7),
        ).thenAnswer((_) async => [_mediaFile(id: 1)]);
        when(() => movieRepo.deleteMovieFile(any())).thenAnswer((_) async {});
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});

        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [_torrent(hash: 'HASHAAA111', name: 'release.mkv')],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovieWithAction(7);

        expect(result.torrentHashesDeleted, ['hashaaa111']);
      },
    );

    group('catalog deletion failure', () {
      test(
        'purgeMovies leaves downloads untouched when Radarr catalog deletion fails',
        () async {
          final movieRepo = MockMovieRepository();
          final qb = MockQBittorrentService();

          when(() => movieRepo.getMovieHistory(7)).thenAnswer(
            (_) async => [
              _historyEvent(
                eventType: 'grabbed',
                movieId: 7,
                downloadId: 'MOVIEHASH01',
              ),
            ],
          );
          when(
            () => movieRepo.getQueue(
              page: any(named: 'page'),
              pageSize: any(named: 'pageSize'),
              sortKey: any(named: 'sortKey'),
              sortDirection: any(named: 'sortDirection'),
            ),
          ).thenAnswer(
            (_) async => QueueItems(
              page: 1,
              pageSize: 20,
              sortKey: 'timeleft',
              sortDirection: 'ascending',
              totalRecords: 1,
              records: [
                _queueItem(id: 50, movieId: 7, downloadId: 'MOVIEHASH01'),
              ],
            ),
          );
          when(() => movieRepo.getMovieFiles(7)).thenAnswer((_) async => []);
          when(
            () => movieRepo.deleteMovie(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
              addExclusion: any(named: 'addExclusion'),
            ),
          ).thenThrow(StateError('Radarr catalog deletion failed'));
          when(() => qb.getTorrents()).thenAnswer(
            (_) async => [_torrent(hash: 'MOVIEHASH01', name: 'Movie.mkv')],
          );

          final result = await _service(
            movieRepo: movieRepo,
            qb: qb,
          ).purgeMovies([7]);

          expect(result.failures, hasLength(1));
          expect(result.failures.single.id, 7);
          expect(result.failures.single.error, isA<StateError>());
          expect(result.catalogDeleted, 0);

          verifyNever(
            () => movieRepo.deleteQueueItem(
              any(),
              removeFromClient: any(named: 'removeFromClient'),
              blocklist: any(named: 'blocklist'),
              skipRedownload: any(named: 'skipRedownload'),
            ),
          );
          verifyNever(() => movieRepo.deleteMovieFile(any()));
          verify(() => qb.getTorrents()).called(1);
          verifyNever(
            () => qb.deleteTorrents(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
            ),
          );
        },
      );

      test(
        'purgeSeriesList leaves downloads untouched when Sonarr catalog deletion fails',
        () async {
          final seriesRepo = MockSeriesRepository();
          final qb = MockQBittorrentService();

          when(() => seriesRepo.getSeriesHistory(42)).thenAnswer(
            (_) async => [
              _historyEvent(
                eventType: 'grabbed',
                movieId: 0,
                seriesId: 42,
                downloadId: 'SERIESHASH01',
              ),
            ],
          );
          when(
            () => seriesRepo.getQueue(
              page: any(named: 'page'),
              pageSize: any(named: 'pageSize'),
              sortKey: any(named: 'sortKey'),
              sortDirection: any(named: 'sortDirection'),
            ),
          ).thenAnswer(
            (_) async => QueueItems(
              page: 1,
              pageSize: 20,
              sortKey: 'timeleft',
              sortDirection: 'ascending',
              totalRecords: 1,
              records: [
                _queueItem(id: 60, seriesId: 42, downloadId: 'SERIESHASH01'),
              ],
            ),
          );
          when(() => seriesRepo.getSeriesFiles(42)).thenAnswer((_) async => []);
          when(
            () => seriesRepo.deleteSeries(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
              addExclusion: any(named: 'addExclusion'),
            ),
          ).thenThrow(StateError('Sonarr catalog deletion failed'));
          when(() => qb.getTorrents()).thenAnswer(
            (_) async => [_torrent(hash: 'SERIESHASH01', name: 'Series.mkv')],
          );

          final result = await _service(
            movieRepo: MockMovieRepository(),
            seriesRepo: seriesRepo,
            qb: qb,
          ).purgeSeriesList([42]);

          expect(result.failures, hasLength(1));
          expect(result.failures.single.id, 42);
          expect(result.catalogDeleted, 0);

          verifyNever(
            () => seriesRepo.deleteQueueItem(
              any(),
              removeFromClient: any(named: 'removeFromClient'),
              blocklist: any(named: 'blocklist'),
              skipRedownload: any(named: 'skipRedownload'),
            ),
          );
          verifyNever(() => seriesRepo.deleteSeriesFile(any()));
          verify(() => qb.getTorrents()).called(1);
          verifyNever(
            () => qb.deleteTorrents(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
            ),
          );
        },
      );
    });
    group('a batch with a failing item', () {
      late MockMovieRepository movieRepo;
      late MockSeriesRepository seriesRepo;
      late MockQBittorrentService qb;

      /// Movies 1, 2 and 3 and series 41, 42 and 43, each with one grabbed
      /// torrent that qBittorrent holds.
      setUp(() {
        movieRepo = MockMovieRepository();
        seriesRepo = MockSeriesRepository();
        qb = MockQBittorrentService();
        for (final id in [1, 2, 3]) {
          when(() => movieRepo.getMovieHistory(id)).thenAnswer(
            (_) async => [
              _historyEvent(
                eventType: 'grabbed',
                movieId: id,
                downloadId: 'MOVIEHASH$id',
              ),
            ],
          );
          when(() => movieRepo.getMovieFiles(id)).thenAnswer((_) async => []);
        }
        for (final id in [41, 42, 43]) {
          when(() => seriesRepo.getSeriesHistory(id)).thenAnswer(
            (_) async => [
              _historyEvent(
                eventType: 'grabbed',
                movieId: 0,
                seriesId: id,
                downloadId: 'SERIESHASH$id',
              ),
            ],
          );
          when(() => seriesRepo.getSeriesFiles(id)).thenAnswer((_) async => []);
        }
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => seriesRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            sortKey: any(named: 'sortKey'),
            sortDirection: any(named: 'sortDirection'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 0,
            records: const [],
          ),
        );
        when(
          () => movieRepo.deleteMovie(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => seriesRepo.deleteSeries(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenAnswer((_) async {});
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            for (final id in [1, 2, 3])
              _torrent(hash: 'MOVIEHASH$id', name: 'Movie.$id.mkv'),
            for (final id in [41, 42, 43])
              _torrent(hash: 'SERIESHASH$id', name: 'Series.$id.mkv'),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});
      });

      test('purgeMovies goes on after a failure and reports it', () async {
        // Given the catalog refuses the second movie
        when(
          () => movieRepo.deleteMovie(
            2,
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenThrow(StateError('Radarr refused'));

        // When
        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovies([1, 2, 3]);

        // Then the other two went through and only the second is reported
        expect(result.catalogDeleted, 2);
        expect(result.torrentHashesDeleted, ['moviehash1', 'moviehash3']);
        expect(result.failures.map((f) => f.id), [2]);
        verify(
          () =>
              movieRepo.deleteMovie(3, deleteFiles: true, addExclusion: false),
        ).called(1);
      });

      test('purgeMovies aborts a movie before catalog deletion when '
          'qBittorrent cannot be read', () async {
        var reads = 0;
        when(() => qb.getTorrents()).thenAnswer((_) async {
          reads++;
          if (reads == 2) throw StateError('qBittorrent down');
          return [
            for (final id in [1, 2, 3])
              _torrent(hash: 'MOVIEHASH$id', name: 'Movie.$id.mkv'),
          ];
        });

        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovies([1, 2, 3]);

        verifyNever(
          () =>
              movieRepo.deleteMovie(2, deleteFiles: true, addExclusion: false),
        );
        expect(result.failures.map((f) => f.id), [2]);
        expect(result.catalogDeleted, 2);
        expect(result.torrentHashesDeleted, ['moviehash1', 'moviehash3']);
      });

      test('purgeSeriesList goes on after a failure and reports it', () async {
        // Given the catalog refuses the first series
        when(
          () => seriesRepo.deleteSeries(
            41,
            deleteFiles: any(named: 'deleteFiles'),
            addExclusion: any(named: 'addExclusion'),
          ),
        ).thenThrow(StateError('Sonarr refused'));

        // When
        final result = await _service(
          movieRepo: MockMovieRepository(),
          seriesRepo: seriesRepo,
          qb: qb,
        ).purgeSeriesList([41, 42, 43]);

        // Then
        expect(result.catalogDeleted, 2);
        expect(result.torrentHashesDeleted, ['serieshash42', 'serieshash43']);
        expect(result.failures.map((f) => f.id), [41]);
      });

      test('a batch without a failure reports none', () async {
        final result = await _service(
          movieRepo: movieRepo,
          qb: qb,
        ).purgeMovies([1, 2]);

        expect(result.failures, isEmpty);
        expect(result.catalogDeleted, 2);
      });
    });

    group('multi-season packs', () {
      late MockSeriesRepository seriesRepo;
      late MockQBittorrentService qb;

      /// Season 1 holds episodes 1 and 2, season 2 holds episode 11. One pack
      /// covers season 1 only, the other covers the whole series and has a
      /// cross-seed copy.
      setUp(() {
        seriesRepo = MockSeriesRepository();
        qb = MockQBittorrentService();
        when(() => seriesRepo.getSeriesHistory(42)).thenAnswer(
          (_) async => [
            for (final episodeId in [1, 2])
              _historyEvent(
                eventType: 'grabbed',
                movieId: 0,
                seriesId: 42,
                downloadId: 'S01PACK',
                episodeId: episodeId,
              ),
            for (final episodeId in [1, 2, 11])
              _historyEvent(
                eventType: 'grabbed',
                movieId: 0,
                seriesId: 42,
                downloadId: 'FULLPACK',
                episodeId: episodeId,
              ),
          ],
        );
        when(
          () => seriesRepo.deleteSeriesFiles(
            42,
            seasonNumber: any(named: 'seasonNumber'),
          ),
        ).thenAnswer((_) async => 2);
        when(() => qb.getTorrents()).thenAnswer(
          (_) async => [
            _torrent(hash: 'S01PACK', name: 'Show.S01.1080p'),
            _torrent(hash: 'FULLPACK', name: 'Show.Complete.1080p'),
            _torrent(hash: 'FULLXSEED', name: 'show.complete.1080p'),
          ],
        );
        when(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        ).thenAnswer((_) async {});
      });

      PurgeService service() => _service(
        movieRepo: MockMovieRepository(),
        seriesRepo: seriesRepo,
        qb: qb,
      );

      test('previewSeason lists the pack spanning other seasons', () async {
        final preview = await service().previewSeason(
          42,
          [1, 2],
          scopeEpisodeIds: [1, 2],
        );

        expect(preview.sharedPackCandidates.map((t) => t.hash), ['FULLPACK']);
        expect(preview.crossSeedCandidates.map((t) => t.hash), ['FULLXSEED']);
        expect(
          preview.torrentsToDelete.map((t) => t.hash),
          containsAll(['S01PACK', 'FULLPACK', 'FULLXSEED']),
        );
        verifyNever(
          () =>
              qb.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
        );
      });

      test('previewSeason flags nothing when the scope covers every season the '
          'pack spans', () async {
        final preview = await service().previewSeason(
          42,
          [1, 2],
          scopeEpisodeIds: [1, 2, 11],
        );

        expect(preview.sharedPackCandidates, isEmpty);
      });

      test('previewSeason defaults the scope to the purged episodes', () async {
        final preview = await service().previewSeason(42, [1, 2]);

        expect(preview.sharedPackCandidates.map((t) => t.hash), ['FULLPACK']);
      });

      test('purgeSeason keeps an unapproved multi-season pack', () async {
        final result = await service().purgeSeason(
          42,
          1,
          [1, 2],
          scopeEpisodeIds: [1, 2],
        );

        expect(result.torrentHashesDeleted, ['s01pack']);
        expect(result.crossSeedDuplicatesDeleted, isEmpty);
        verify(
          () => qb.deleteTorrents(['s01pack'], deleteFiles: true),
        ).called(1);
      });

      test('purgeSeason deletes an approved multi-season pack', () async {
        final result = await service().purgeSeason(
          42,
          1,
          [1, 2],
          scopeEpisodeIds: [1, 2],
          approvedSharedPackHashes: {'fullpack'},
        );

        expect(result.torrentHashesDeleted, ['s01pack', 'fullpack']);
        // The cross-seed copy still needs its own approval.
        expect(result.crossSeedDuplicatesDeleted, isEmpty);
      });

      test('purgeSeason deletes the pack without approval when every season it '
          'spans is purged', () async {
        final result = await service().purgeSeason(
          42,
          1,
          [1, 2],
          scopeEpisodeIds: [1, 2, 11],
        );

        expect(result.torrentHashesDeleted, ['s01pack', 'fullpack']);
      });

      test(
        'purgeSeason keeps the approved cross-seed of a refused pack',
        () async {
          final result = await service().purgeSeason(
            42,
            1,
            [1, 2],
            scopeEpisodeIds: [1, 2],
            approvedCrossSeedHashes: {'fullxseed'},
          );

          // Neither the pack nor its copy, which usually shares its data.
          expect(result.torrentHashesDeleted, ['s01pack']);
          expect(result.crossSeedDuplicatesDeleted, isEmpty);
          verify(
            () => qb.deleteTorrents(['s01pack'], deleteFiles: true),
          ).called(1);
        },
      );

      test('purgeSeason deletes the cross-seed once both it and its pack are '
          'approved', () async {
        final result = await service().purgeSeason(
          42,
          1,
          [1, 2],
          scopeEpisodeIds: [1, 2],
          approvedSharedPackHashes: {'fullpack'},
          approvedCrossSeedHashes: {'fullxseed'},
        );

        expect(result.torrentHashesDeleted, ['s01pack', 'fullpack']);
        expect(result.crossSeedDuplicatesDeleted, ['fullxseed']);
      });

      test(
        'purgeSeason announces nothing when qBittorrent refuses the delete',
        () async {
          // Given the client answers the delete with a 409
          final notifications = MockInAppNotificationService();
          when(
            () => notifications.addNotification(any()),
          ).thenAnswer((_) async {});
          final request = RequestOptions(path: '/api/v2/torrents/delete');
          when(
            () => qb.deleteTorrents(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
            ),
          ).thenAnswer(
            (_) => Future.error(
              DioException.badResponse(
                statusCode: 409,
                requestOptions: request,
                response: Response<dynamic>(
                  requestOptions: request,
                  statusCode: 409,
                ),
              ),
            ),
          );

          // When
          await expectLater(
            _service(
              movieRepo: MockMovieRepository(),
              seriesRepo: seriesRepo,
              qb: qb,
              notifications: notifications,
            ).purgeSeason(42, 1, [1, 2], scopeEpisodeIds: [1, 2]),
            throwsA(isA<DioException>()),
          );

          // Then no torrent is reported as purged
          verifyNever(() => notifications.addNotification(any()));
        },
      );

      test(
        'purgeSeason keeps an approved cross-seed under Keep seeding when it '
        'has not seeded long enough',
        () async {
          // Given a copy that seeded for 10 minutes and a 1 hour minimum
          when(() => qb.getTorrents()).thenAnswer(
            (_) async => [
              _torrent(
                hash: 'S01PACK',
                name: 'Show.S01.1080p',
                seedingTime: 7200,
              ),
              _torrent(
                hash: 'S01XSEED',
                name: 'show.s01.1080p',
                seedingTime: 600,
              ),
            ],
          );

          // When the user keeps what is still seeding, and approves the copy
          final result = await service().purgeSeason(
            42,
            1,
            [1, 2],
            scopeEpisodeIds: [1, 2],
            action: SeedingAction.keepBelowThreshold,
            minimumSeedingSeconds: 3600,
            approvedCrossSeedHashes: {'s01xseed'},
          );

          // Then the copy stays: the approval cannot override Keep seeding
          expect(result.torrentHashesDeleted, ['s01pack']);
          expect(result.crossSeedDuplicatesDeleted, isEmpty);
        },
      );

      test(
        'purgeSeason reports source and cross-seed torrents in torrentsDeleted',
        () async {
          final result = await service().purgeSeason(
            42,
            1,
            [1, 2],
            scopeEpisodeIds: [1, 2],
            approvedSharedPackHashes: {'fullpack'},
            approvedCrossSeedHashes: {'fullxseed'},
          );

          // The snackbar used to count only the two source torrents.
          expect(result.torrentHashesDeleted, hasLength(2));
          expect(result.crossSeedDuplicatesDeleted, hasLength(1));
          expect(result.torrentsDeleted, 3);
        },
      );

      test(
        'crossSeedCandidatesFor drops copies of the packs the user keeps',
        () async {
          final preview = await service().previewSeason(
            42,
            [1, 2],
            scopeEpisodeIds: [1, 2],
          );

          expect(preview.crossSeedCandidatesFor(const {}), isEmpty);
          expect(
            preview.crossSeedCandidatesFor({'fullpack'}).map((t) => t.hash),
            ['FULLXSEED'],
          );
        },
      );

      test(
        'purgeSeason still honors the seeding threshold for approved packs',
        () async {
          when(() => qb.getTorrents()).thenAnswer(
            (_) async => [
              _torrent(hash: 'S01PACK', name: 'Show.S01.1080p'),
              _torrent(hash: 'FULLPACK', name: 'Show.Complete.1080p'),
            ],
          );

          final result = await service().purgeSeason(
            42,
            1,
            [1, 2],
            scopeEpisodeIds: [1, 2],
            approvedSharedPackHashes: {'fullpack'},
            action: SeedingAction.keepBelowThreshold,
            minimumSeedingSeconds: 3600,
          );

          expect(result.torrentHashesDeleted, isEmpty);
          verifyNever(
            () => qb.deleteTorrents(
              any(),
              deleteFiles: any(named: 'deleteFiles'),
            ),
          );
        },
      );
    });
  });
}
