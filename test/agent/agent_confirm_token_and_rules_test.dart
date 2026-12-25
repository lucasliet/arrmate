import 'package:arrmate/agent/agent_confirm_store.dart';
import 'package:arrmate/agent/agent_error.dart';
import 'package:arrmate/core/services/purge_service.dart';
import 'package:arrmate/core/utils/torrent_deletion_rules.dart';
import 'package:arrmate/core/utils/torrent_pause_settle.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Torrent _makeTorrent({
  required String hash,
  required TorrentStatus status,
  required int seedingTime,
  String? name,
}) {
  return Torrent(
    hash: hash,
    name: name ?? 'Torrent-$hash',
    size: 1000,
    progress: status.isSeeding ? 1.0 : 0.5,
    dlspeed: 0,
    upspeed: 0,
    eta: 0,
    ratio: 1.0,
    status: status,
    state: status.name,
    tags: const [],
    savePath: '/downloads',
    numSeeds: 1,
    numLeechs: 0,
    downloaded: 500,
    uploaded: 500,
    amountLeft: 500,
    addedOn: 1700000000,
    priority: 1,
    seedingTime: seedingTime,
  );
}

void main() {
  group('Pure deletion & settle rules', () {
    test(
      'planTorrentBulkDelete flags belowThreshold regardless of status and always deletes files',
      () {
        final downloadingShort = _makeTorrent(
          hash: 'h1',
          status: TorrentStatus.downloading,
          seedingTime: 0,
        );
        final seedingShort = _makeTorrent(
          hash: 'h2',
          status: TorrentStatus.uploading,
          seedingTime: 10 * 86400,
        );
        final seedingLong = _makeTorrent(
          hash: 'h3',
          status: TorrentStatus.uploading,
          seedingTime: 25 * 86400,
        );

        final plan = planTorrentBulkDelete([
          downloadingShort,
          seedingShort,
          seedingLong,
        ], minimumSeedingDays: 20);

        expect(plan.deleteFiles, isTrue);
        expect(plan.requiresSeedingAction, isTrue);
        expect(plan.belowThresholdHashes, {'h1', 'h2'});

        // Frozen belowThresholdHashes governs keepBelowThreshold even if torrent
        // seedingTime changes later.
        final agedH2 = _makeTorrent(
          hash: 'h2',
          status: TorrentStatus.uploading,
          seedingTime: 99 * 86400,
        );
        final keptTargets = resolveTorrentBulkDeleteTargets(
          [downloadingShort, agedH2, seedingLong],
          belowThresholdHashes: plan.belowThresholdHashes,
          action: SeedingAction.keepBelowThreshold,
        );
        expect(keptTargets.map((t) => t.hash), ['h3']);

        final allTargets = resolveTorrentBulkDeleteTargets(
          [downloadingShort, agedH2, seedingLong],
          belowThresholdHashes: plan.belowThresholdHashes,
          action: SeedingAction.deleteAll,
        );
        expect(allTargets.map((t) => t.hash), ['h1', 'h2', 'h3']);

        final cancelledTargets = resolveTorrentBulkDeleteTargets(
          [downloadingShort, agedH2, seedingLong],
          belowThresholdHashes: plan.belowThresholdHashes,
          action: SeedingAction.cancel,
        );
        expect(cancelledTargets, isEmpty);
      },
    );

    test(
      'planSingleTorrentRemove warns ONLY when status.isSeeding && seedingTime < minimum',
      () {
        final downloading = _makeTorrent(
          hash: 'dl',
          status: TorrentStatus.downloading,
          seedingTime: 0,
        );
        final pausedDl = _makeTorrent(
          hash: 'pdl',
          status: TorrentStatus.pausedDL,
          seedingTime: 0,
        );
        final seedingShort = _makeTorrent(
          hash: 'seed-short',
          status: TorrentStatus.uploading,
          seedingTime: 5 * 86400,
        );
        final pausedUpShort = _makeTorrent(
          hash: 'paused-up',
          status: TorrentStatus.pausedUP,
          seedingTime: 5 * 86400,
        );
        final seedingLong = _makeTorrent(
          hash: 'seed-long',
          status: TorrentStatus.uploading,
          seedingTime: 30 * 86400,
        );

        expect(
          planSingleTorrentRemove(
            downloading,
            deleteFiles: false,
            minimumSeedingDays: 20,
          ).needsSeedingWarning,
          isFalse,
        );
        expect(
          planSingleTorrentRemove(
            pausedDl,
            deleteFiles: true,
            minimumSeedingDays: 20,
          ).needsSeedingWarning,
          isFalse,
        );
        expect(
          planSingleTorrentRemove(
            seedingShort,
            deleteFiles: false,
            minimumSeedingDays: 20,
          ).needsSeedingWarning,
          isTrue,
        );
        expect(
          planSingleTorrentRemove(
            pausedUpShort,
            deleteFiles: true,
            minimumSeedingDays: 20,
          ).needsSeedingWarning,
          isTrue,
        );
        expect(
          planSingleTorrentRemove(
            seedingLong,
            deleteFiles: true,
            minimumSeedingDays: 20,
          ).needsSeedingWarning,
          isFalse,
        );
        expect(
          planSingleTorrentRemove(
            seedingShort,
            deleteFiles: true,
            minimumSeedingDays: 0,
          ).needsSeedingWarning,
          isFalse,
        );
      },
    );

    test(
      'planQueueItemRemove preserves explicit flags without seeding check',
      () {
        const item = QueueItem(
          id: 7,
          instanceId: 'radarr-1',
          instanceType: InstanceType.radarr,
          title: 'Dune',
          status: QueueStatus.downloading,
          protocol: 'torrent',
          sizeleft: 100,
        );
        final plan = planQueueItemRemove(
          item,
          removeFromClient: false,
          blocklist: true,
          skipRedownload: true,
        );
        expect(plan.removeFromClient, isFalse);
        expect(plan.blocklist, isTrue);
        expect(plan.skipRedownload, isTrue);
      },
    );

    test(
      'torrentPauseSettled and waitForTorrentPauseSettle compare hashes case-insensitively',
      () async {
        final torrent = _makeTorrent(
          hash: 'abc123',
          status: TorrentStatus.pausedDL,
          seedingTime: 0,
        );
        expect(torrentPauseSettled([torrent], 'ABC123', paused: true), isTrue);
        expect(
          torrentPauseSettled([torrent], 'ABC123', paused: false),
          isFalse,
        );

        final result = await waitForTorrentPauseSettle(
          hashes: const ['ABC123'],
          paused: true,
          fetchTorrents: () async => [torrent],
        );
        expect(result.settled, isTrue);
        expect(result.attempts, 1);
        expect(result.unsettledHashes, isEmpty);
      },
    );

    test(
      'waitForTorrentPauseSettle retries up to 5x1s and reports settled/unsettled accurately',
      () async {
        var reads = 0;
        final delays = <Duration>[];
        final settledResult = await waitForTorrentPauseSettle(
          hashes: const ['h1'],
          paused: true,
          delay: (d) async => delays.add(d),
          fetchTorrents: () async {
            reads++;
            return [
              _makeTorrent(
                hash: 'h1',
                status: reads < 3
                    ? TorrentStatus.downloading
                    : TorrentStatus.pausedDL,
                seedingTime: 0,
              ),
            ];
          },
        );
        expect(settledResult.settled, isTrue);
        expect(settledResult.attempts, 3);
        expect(settledResult.unsettledHashes, isEmpty);
        expect(delays, [
          torrentPauseSettleInterval,
          torrentPauseSettleInterval,
        ]);

        // Unsettled after 5 attempts.
        final unsettledDelays = <Duration>[];
        final unsettled = await waitForTorrentPauseSettle(
          hashes: const ['h1'],
          paused: true,
          delay: (d) async => unsettledDelays.add(d),
          fetchTorrents: () async => [
            _makeTorrent(
              hash: 'h1',
              status: TorrentStatus.downloading,
              seedingTime: 0,
            ),
          ],
        );
        expect(unsettled.settled, isFalse);
        expect(unsettled.attempts, torrentPauseSettleAttempts);
        expect(unsettled.unsettledHashes, ['h1']);
        expect(unsettledDelays.length, torrentPauseSettleAttempts - 1);
      },
    );
  });

  group('AgentConfirmStore lifecycle', () {
    test(
      'enforces single-use, 60s TTL, instance/setting/param binding, and restart invalidation',
      () {
        var now = DateTime.utc(2026, 12, 24, 0, 0, 0);
        final store = AgentConfirmStore(clock: () => now);

        final mismatched = store.issue(
          action: 'torrents.delete',
          targets: const ['b', 'a'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          belowThresholdHashes: const {'a'},
          params: const {'deleteFiles': true},
        );

        // Mismatched targets reject AND consume the token (single-use on
        // binding failure too).
        expect(
          () => store.consume(
            token: mismatched.token,
            action: 'torrents.delete',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
            expectedTargets: const ['c'],
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);
        // Replay with the originally correct targets is now rejected.
        expect(
          () => store.consume(
            token: mismatched.token,
            action: 'torrents.delete',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
            expectedTargets: const ['a', 'b'],
            expectedParams: const {'deleteFiles': true},
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );

        final record = store.issue(
          action: 'torrents.delete',
          targets: const ['b', 'a'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          belowThresholdHashes: const {'a'},
          params: const {'deleteFiles': true},
        );

        // Valid consume succeeds once.
        final consumed = store.consume(
          token: record.token,
          action: 'torrents.delete',
          currentQBittorrentInstanceId: 'qbit-1',
          currentMinimumSeedingDays: 20,
          expectedTargets: const ['a', 'b'],
          expectedParams: const {'deleteFiles': true},
        );
        expect(consumed.belowThresholdHashes, {'a'});

        // Replay fails (single-use).
        expect(
          () => store.consume(
            token: record.token,
            action: 'torrents.delete',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );

        // TTL expiry after 60s.
        final expiring = store.issue(
          action: 'torrents.remove',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          params: const {'deleteFiles': false},
        );
        now = now.add(const Duration(seconds: 61));
        expect(
          () => store.consume(
            token: expiring.token,
            action: 'torrents.remove',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenExpired,
            ),
          ),
        );

        // Invalidated on qBittorrent instance change.
        final instanceBound = store.issue(
          action: 'torrents.remove',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
        );
        expect(
          () => store.consume(
            token: instanceBound.token,
            action: 'torrents.remove',
            currentQBittorrentInstanceId: 'qbit-2',
            currentMinimumSeedingDays: 20,
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);

        // Invalidated on minimumSeedingDays change.
        final seedingBound = store.issue(
          action: 'torrents.remove',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
        );
        expect(
          () => store.consume(
            token: seedingBound.token,
            action: 'torrents.remove',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 30,
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);

        // Invalidated on server restart (`invalidateAll`).
        final restartBound = store.issue(
          action: 'queue.remove',
          targets: const ['radarr-1:1'],
        );
        store.invalidateAll();
        expect(
          () =>
              store.consume(token: restartBound.token, action: 'queue.remove'),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
      },
    );

    test(
      'binds destinationFingerprint in peekBound and consume, burning the token on mismatch',
      () {
        final now = DateTime.utc(2026, 12, 25, 0, 0, 0);
        final store = AgentConfirmStore(clock: () => now);
        final record = store.issue(
          action: 'queue.remove',
          targets: const ['radarr-1:55'],
          destinationFingerprint: 'sha256-server-a',
          params: const {'id': 55, 'instanceId': 'radarr-1'},
        );

        expect(
          store.peekBound(
            token: record.token,
            action: 'queue.remove',
            currentDestinationFingerprint: 'sha256-server-a',
          ),
          isNotNull,
        );
        expect(
          store.peekBound(
            token: record.token,
            action: 'queue.remove',
            currentDestinationFingerprint: 'sha256-server-b',
          ),
          isNull,
        );
        expect(store.pendingCount, 1);

        expect(
          () => store.consume(
            token: record.token,
            action: 'queue.remove',
            currentDestinationFingerprint: 'sha256-server-b',
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);

        // Burned token cannot be consumed later even with the original config.
        expect(
          () => store.consume(
            token: record.token,
            action: 'queue.remove',
            currentDestinationFingerprint: 'sha256-server-a',
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
      },
    );

    test(
      'consumes on action/params mismatch, while peekBound and failed pre-consume validation keep the token alive',
      () {
        final now = DateTime.utc(2026, 12, 24, 0, 0, 0);
        final store = AgentConfirmStore(clock: () => now);

        final actionMismatch = store.issue(
          action: 'torrents.remove',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          params: const {'deleteFiles': true},
        );
        expect(
          () => store.consume(
            token: actionMismatch.token,
            action: 'torrents.delete',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);

        final paramsMismatch = store.issue(
          action: 'torrents.remove',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          params: const {'deleteFiles': true},
        );
        expect(
          store.peekBound(
            token: paramsMismatch.token,
            action: 'torrents.remove',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
            expectedParams: const {'deleteFiles': false},
          ),
          isNull,
        );
        expect(store.pendingCount, 1);
        expect(
          () => store.consume(
            token: paramsMismatch.token,
            action: 'torrents.remove',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
            expectedParams: const {'deleteFiles': false},
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.confirmTokenMismatch,
            ),
          ),
        );
        expect(store.pendingCount, 0);

        final preflight = store.issue(
          action: 'torrents.delete',
          targets: const ['h1'],
          qbittorrentInstanceId: 'qbit-1',
          minimumSeedingDays: 20,
          params: const {'deleteFiles': true},
        );
        final peeked = store.peekBound(
          token: preflight.token,
          action: 'torrents.delete',
          currentQBittorrentInstanceId: 'qbit-1',
          currentMinimumSeedingDays: 20,
          expectedTargets: const ['h1'],
          expectedParams: const {'deleteFiles': true},
        );
        expect(peeked?.token, preflight.token);
        expect(store.pendingCount, 1);

        // A pre-consume validation failure (missing seeding decision /
        // threshold race) leaves the token available for a corrected retry.
        expect(
          () => store.consume(
            token: preflight.token,
            action: 'torrents.delete',
            currentQBittorrentInstanceId: 'qbit-1',
            currentMinimumSeedingDays: 20,
            validateBeforeConsume: (_) {
              throw AgentError.invalidParams('seedingAction required');
            },
          ),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.invalidParams,
            ),
          ),
        );
        expect(store.pendingCount, 1);
        final consumed = store.consume(
          token: preflight.token,
          action: 'torrents.delete',
          currentQBittorrentInstanceId: 'qbit-1',
          currentMinimumSeedingDays: 20,
        );
        expect(consumed.token, preflight.token);
        expect(store.pendingCount, 0);
      },
    );
  });
}
