import 'dart:convert';

import 'package:arrmate/agent/agent_action_catalog.dart';
import 'package:arrmate/agent/agent_error.dart';
import 'package:arrmate/agent/agent_server.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/core/security/credential_vault.dart';
import 'package:arrmate/core/security/vault_key_store.dart';
import 'package:arrmate/data/api/qbittorrent_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/repositories.dart';
import 'package:arrmate/l10n/generated/app_localizations.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/settings_provider.dart';
import 'package:arrmate/presentation/screens/activity/activity_screen.dart';
import 'package:arrmate/presentation/screens/activity/activity_tabs.dart';
import 'package:arrmate/presentation/screens/activity/providers/history_provider.dart';
import 'package:arrmate/presentation/screens/activity/providers/qbittorrent_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockQBittorrentService extends Mock implements QBittorrentService {}

class _MockMovieRepository extends Mock implements MovieRepository {}

class _MockInstanceRepository extends Mock implements InstanceRepository {}

class _MutableInstancesNotifier extends InstancesNotifier {
  final List<Instance> _initial;

  _MutableInstancesNotifier(this._initial);

  @override
  InstancesState build() {
    return InstancesState(instances: _initial, isLoading: false);
  }
}

class _FixedSettingsNotifier extends SettingsNotifier {
  final SettingsState _initial;

  _FixedSettingsNotifier(this._initial);

  @override
  SettingsState build() => _initial;
}

class _FailingVaultKeyStore implements VaultKeyStore {
  @override
  bool get supportsKeys => true;

  @override
  Future<void> delete() async {}

  @override
  Future<Never> read() async => throw const VaultKeyUnavailable();

  @override
  Future<void> write(dynamic key) async => throw const VaultKeyUnavailable();
}

Torrent _torrent(
  String hash, {
  TorrentStatus status = TorrentStatus.uploading,
  int seedingTime = 100,
}) {
  return Torrent(
    hash: hash,
    name: 'Release.$hash',
    size: 1024,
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
    downloaded: 1024,
    uploaded: 1024,
    amountLeft: 0,
    addedOn: 1700000000,
    priority: 1,
    seedingTime: seedingTime,
    magnetUri: 'magnet:?xt=urn:btih:$hash',
  );
}

MovieRepository _movieRepoWithHistory({
  required int totalRecords,
  required int idBase,
}) {
  final repository = _MockMovieRepository();
  when(
    () => repository.getHistory(
      page: any(named: 'page'),
      pageSize: any(named: 'pageSize'),
      eventType: any(named: 'eventType'),
      includeMovie: any(named: 'includeMovie'),
    ),
  ).thenAnswer((invocation) async {
    final page = invocation.namedArguments[#page] as int;
    return HistoryPage(
      page: page,
      pageSize: 1,
      totalRecords: totalRecords,
      records: [
        HistoryEvent(
          id: idBase + page,
          eventType: HistoryEventType.grabbed,
          date: DateTime.utc(2026, 12, 24, page),
          sourceTitle: 'Dune.2021.1080p',
          quality: const MediaQuality(
            revision: 1,
            quality: QualityInfo(
              id: 1,
              name: 'Bluray-1080p',
              source: 'bluray',
              resolution: 1080,
            ),
          ),
        ),
      ],
    );
  });
  return repository;
}

List<int> _historyIds(Map<String, dynamic> result) => [
  for (final item in result['items'] as List) item['id'] as int,
];

void main() {
  setUpAll(() {
    registerFallbackValue(Instance.radarrVoid);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('qBittorrent auth lock', () {
    test(
      'caches UnauthorizedError across autoDispose expiry until retryAuth or instance change',
      () async {
        final qbit1 = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit 1',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:wrong',
        );
        final qbit2 = Instance(
          id: 'qbit-2',
          type: InstanceType.qbittorrent,
          label: 'qBit 2',
          url: 'http://127.0.0.1:8081',
          apiKey: 'admin:right',
        );

        final service1 = _MockQBittorrentService();
        final service2 = _MockQBittorrentService();
        var service1GetCount = 0;
        var service1AllowRetryCount = 0;
        var service1ShouldFail = true;

        when(() => service1.allowAuthenticationRetry()).thenAnswer((_) {
          service1AllowRetryCount++;
        });
        when(() => service1.getTorrents()).thenAnswer((_) async {
          service1GetCount++;
          if (service1ShouldFail) {
            throw const UnauthorizedError(qbittorrentCredentialFailureMessage);
          }
          return [_torrent('a' * 40)];
        });

        when(() => service2.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => service2.getTorrents(),
        ).thenAnswer((_) async => [_torrent('b' * 40)]);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([qbit1, qbit2]),
            ),
            qbittorrentServiceProvider.overrideWith((ref) {
              final current = ref.watch(currentQBittorrentInstanceProvider);
              return current?.id == qbit2.id ? service2 : service1;
            }),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        // 1st call fails with UnauthorizedError and engages lock.
        await expectLater(
          () => server.actionExecutor.execute('torrents.list', const {}),
          throwsA(
            isA<AgentError>()
                .having(
                  (e) => e.code,
                  'code',
                  AgentErrorCode.upstreamUnauthorized,
                )
                .having((e) => e.statusCode, 'statusCode', 502),
          ),
        );
        expect(service1GetCount, 1);

        // Simulate autoDispose TTL expiration: evict subscription and invalidate.
        server.providerCache.evict(qbittorrentTorrentsProvider);
        container.invalidate(qbittorrentTorrentsProvider);

        // Subsequent calls must return cached auth error WITHOUT calling
        // getTorrents() or allowAuthenticationRetry().
        await expectLater(
          () => server.actionExecutor.execute('torrents.list', const {}),
          throwsA(
            isA<AgentError>().having(
              (e) => e.details?['cachedAuthLock'],
              'cachedAuthLock',
              isTrue,
            ),
          ),
        );
        await expectLater(
          () => server.actionExecutor.execute('torrents.pause', {
            'hashes': ['a' * 40],
          }),
          throwsA(
            isA<AgentError>()
                .having(
                  (e) => e.code,
                  'code',
                  AgentErrorCode.upstreamUnauthorized,
                )
                .having((e) => e.statusCode, 'statusCode', 502),
          ),
        );
        expect(service1GetCount, 1);

        // Explicit torrents.retryAuth clears the lock and retries.
        service1ShouldFail = false;
        final retryResult = await server.actionExecutor.execute(
          'torrents.retryAuth',
          const {},
        );
        expect(retryResult['retried'], isTrue);
        expect(retryResult['total'], 1);
        expect(service1AllowRetryCount, greaterThanOrEqualTo(1));
        expect(service1GetCount, 2);

        // Re-lock on service1, then switch active instance to qbit2 -> lock resets.
        service1ShouldFail = true;
        await expectLater(
          () =>
              server.actionExecutor.execute('torrents.list', {'refresh': true}),
          throwsA(isA<AgentError>()),
        );
        await container
            .read(instancesProvider.notifier)
            .selectInstance(InstanceType.qbittorrent, qbit2.id);
        final afterSwitch = await server.actionExecutor.execute(
          'torrents.list',
          {'refresh': true},
        );
        expect(afterSwitch['total'], 1);
        expect((afterSwitch['items'] as List).first['hash'], 'b' * 40);
      },
    );
  });

  group('Headless read & write actions (with tabs closed)', () {
    test(
      'history.list reads repository directly without mutating global UI filters',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://127.0.0.1:7878',
          apiKey: 'k',
        );
        final movieRepo = _MockMovieRepository();
        when(
          () => movieRepo.getHistory(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            eventType: any(named: 'eventType'),
            includeMovie: any(named: 'includeMovie'),
          ),
        ).thenAnswer((invocation) async {
          final page = invocation.namedArguments[#page] as int;
          final eventType =
              invocation.namedArguments[#eventType] as HistoryEventType?;
          return HistoryPage(
            page: page,
            pageSize: 1,
            totalRecords: 2,
            records: [
              HistoryEvent(
                id: page * 10,
                eventType: eventType ?? HistoryEventType.grabbed,
                date: DateTime.utc(2026, 12, 24, 1, page),
                sourceTitle: 'Dune.2021.1080p',
                quality: const MediaQuality(
                  revision: 1,
                  quality: QualityInfo(
                    id: 1,
                    name: 'Bluray-1080p',
                    source: 'bluray',
                    resolution: 1080,
                  ),
                ),
              ),
            ],
          );
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([radarr]),
            ),
            movieRepositoryForInstanceProvider(
              radarr,
            ).overrideWithValue(movieRepo),
          ],
        );
        addTearDown(container.dispose);

        // Set UI global filters to something distinct.
        container.read(historyEventTypeFilterProvider.notifier).state =
            HistoryEventType.failed;
        container.read(historyInstanceFilterProvider.notifier).state =
            'other-instance';

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final page1 = await server.actionExecutor.execute('history.list', {
          'eventType': 'grabbed',
          'page': 1,
          'pageSize': 1,
        });
        expect(page1['hasMore'], isTrue);
        expect((page1['cursors'] as Map)['radarr-1'], 2);
        expect((page1['items'] as List).length, 1);

        // Global UI filters stayed untouched!
        expect(
          container.read(historyEventTypeFilterProvider),
          HistoryEventType.failed,
        );
        expect(container.read(historyInstanceFilterProvider), 'other-instance');
      },
    );

    test(
      'history.list cursors can be sent back until every instance is exhausted',
      () async {
        final shortHistory = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          url: 'http://127.0.0.1:7878',
          apiKey: 'k1',
        );
        final longHistory = Instance(
          id: 'radarr-2',
          type: InstanceType.radarr,
          url: 'http://127.0.0.1:7879',
          apiKey: 'k2',
        );
        final shortRepo = _movieRepoWithHistory(totalRecords: 1, idBase: 100);
        final longRepo = _movieRepoWithHistory(totalRecords: 2, idBase: 200);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([shortHistory, longHistory]),
            ),
            movieRepositoryForInstanceProvider(
              shortHistory,
            ).overrideWithValue(shortRepo),
            movieRepositoryForInstanceProvider(
              longHistory,
            ).overrideWithValue(longRepo),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final page1 = await server.actionExecutor.execute('history.list', {
          'pageSize': 1,
        });
        expect(_historyIds(page1), unorderedEquals([101, 201]));
        expect(page1['hasMore'], isTrue);
        expect(page1['cursors'], {'radarr-2': 2});

        final page2 = await server.actionExecutor.execute('history.list', {
          'pageSize': 1,
          'cursors': page1['cursors'],
        });
        expect(_historyIds(page2), [202]);
        expect(page2['hasMore'], isFalse);
        expect(page2['cursors'], isEmpty);
      },
    );

    test(
      'instances.add uses validateAndSaveInstance, redacts output, and maps VaultKeyUnavailable to vaultUnavailable',
      () async {
        final instanceRepo = _MockInstanceRepository();
        when(() => instanceRepo.getSystemStatus(any())).thenAnswer(
          (_) async => const InstanceStatus(
            appName: 'Radarr',
            instanceName: 'Lab Radarr',
            version: '5.18.4',
          ),
        );
        when(
          () => instanceRepo.getTags(any()),
        ).thenAnswer((_) async => const []);

        final container = ProviderContainer(
          overrides: [
            instanceRepositoryProvider.overrideWithValue(instanceRepo),
            credentialVaultProvider.overrideWithValue(
              CredentialVault(MemoryVaultKeyStore()),
            ),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final added = await server.actionExecutor.execute('instances.add', {
          'type': 'radarr',
          'label': 'Lab Radarr',
          'url': 'http://127.0.0.1:7878',
          'apiKey': 'super-secret-radarr-key',
        });
        final encoded = jsonEncode(added);
        expect(encoded, isNot(contains('super-secret-radarr-key')));
        expect((added['instance'] as Map)['version'], '5.18.4');

        // VaultKeyUnavailable maps to typed vaultUnavailable error.
        final failingContainer = ProviderContainer(
          overrides: [
            instanceRepositoryProvider.overrideWithValue(instanceRepo),
            credentialVaultProvider.overrideWithValue(
              CredentialVault(_FailingVaultKeyStore()),
            ),
          ],
        );
        addTearDown(failingContainer.dispose);
        final failingServer = AgentServer(
          container: failingContainer,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(failingServer.stop);

        await expectLater(
          () => failingServer.actionExecutor.execute('instances.add', {
            'type': 'radarr',
            'label': 'Vault Fail',
            'url': 'http://127.0.0.1:7878',
            'apiKey': 'secret',
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.vaultUnavailable)
                .having((e) => e.statusCode, 'statusCode', 503),
          ),
        );

        await expectLater(
          () => server.actionExecutor.execute('instances.add', {
            'type': 'radarr',
            'url': 'http://127.0.0.1:7878',
            'apiKey': 'secret',
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.invalidParams)
                .having((e) => e.message, 'message', contains('instances.add'))
                .having((e) => e.message, 'message', isNot(contains('[host]'))),
          ),
        );
      },
    );

    test(
      'headless torrents.delete, torrents.remove, torrents.pause, and queue.remove work with tabs closed',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://127.0.0.1:7878',
          apiKey: 'k',
        );
        final qbit = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:pass',
        );

        final qbitService = _MockQBittorrentService();
        final movieRepo = _MockMovieRepository();

        var liveTorrents = [
          _torrent('h_short', status: TorrentStatus.uploading, seedingTime: 60),
          _torrent(
            'h_long',
            status: TorrentStatus.uploading,
            seedingTime: 30 * 86400,
          ),
          _torrent('h_dl', status: TorrentStatus.downloading, seedingTime: 0),
        ];
        final deletedCalls = <(List<String>, bool)>[];

        when(() => qbitService.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => qbitService.getTorrents(),
        ).thenAnswer((_) async => liveTorrents);
        when(() => qbitService.pauseTorrents(any())).thenAnswer((_) async {
          liveTorrents = [
            for (final t in liveTorrents)
              t.hash == 'h_dl'
                  ? _torrent(
                      'h_dl',
                      status: TorrentStatus.pausedDL,
                      seedingTime: 0,
                    )
                  : t,
          ];
        });
        when(
          () => qbitService.deleteTorrents(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
          ),
        ).thenAnswer((invocation) async {
          final hashes = (invocation.positionalArguments.first as List<String>);
          final deleteFiles = invocation.namedArguments[#deleteFiles] as bool;
          deletedCalls.add((hashes, deleteFiles));
          liveTorrents = liveTorrents
              .where((t) => !hashes.contains(t.hash))
              .toList();
        });

        final queueDeleteCalls = <(int, bool, bool, bool)>[];
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => const QueueItems(
            page: 1,
            pageSize: 20,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: 1,
            records: [
              QueueItem(
                id: 55,
                title: 'Dune',
                status: QueueStatus.downloading,
                protocol: 'torrent',
                sizeleft: 50,
              ),
            ],
          ),
        );
        when(
          () => movieRepo.deleteQueueItem(
            any(),
            removeFromClient: any(named: 'removeFromClient'),
            blocklist: any(named: 'blocklist'),
            skipRedownload: any(named: 'skipRedownload'),
          ),
        ).thenAnswer((invocation) async {
          queueDeleteCalls.add((
            invocation.positionalArguments.first as int,
            invocation.namedArguments[#removeFromClient] as bool,
            invocation.namedArguments[#blocklist] as bool,
            invocation.namedArguments[#skipRedownload] as bool,
          ));
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([radarr, qbit]),
            ),
            settingsProvider.overrideWith(
              () => _FixedSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWithValue(qbitService),
            movieRepositoryForInstanceProvider(
              radarr,
            ).overrideWithValue(movieRepo),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
          settleDelay: (_) async {},
        );
        addTearDown(server.stop);

        // 1. torrents.pause settles cleanly headless.
        final pauseRes = await server.actionExecutor.execute('torrents.pause', {
          'hashes': ['h_dl'],
        });
        expect(pauseRes['settled'], isTrue);
        expect(pauseRes['attempts'], 1);

        // 2. torrents.delete 2-step: step 1 deletes NOTHING and freezes belowThreshold.
        final step1 = await server.actionExecutor.execute('torrents.delete', {
          'hashes': ['h_short', 'h_long'],
        });
        expect(step1['requiresConfirmation'], isTrue);
        expect(deletedCalls, isEmpty);

        // Even if h_short crosses the 20-day threshold before step 2, frozen
        // belowThresholdHashes keeps it protected under keepBelowThreshold!
        liveTorrents = [
          _torrent(
            'h_short',
            status: TorrentStatus.uploading,
            seedingTime: 99 * 86400,
          ),
          liveTorrents[1],
          liveTorrents[2],
        ];

        final step2 = await server.actionExecutor.execute('torrents.delete', {
          'hashes': ['h_short', 'h_long'],
          'confirmToken': step1['confirmToken'],
          'seedingAction': 'keepBelowThreshold',
        });
        expect(step2['deletedHashes'], ['h_long']);
        expect(step2['keptHashes'], ['h_short']);
        expect(deletedCalls, hasLength(1));
        expect(deletedCalls.single.$1, ['h_long']);
        expect(deletedCalls.single.$2, isTrue);

        // 3. torrents.remove 2-step with explicit deleteFiles: false.
        final rm1 = await server.actionExecutor.execute('torrents.remove', {
          'hash': 'h_dl',
          'deleteFiles': false,
        });
        expect((rm1['plan'] as Map)['needsSeedingWarning'], isFalse);
        final rm2 = await server.actionExecutor.execute('torrents.remove', {
          'hash': 'h_dl',
          'deleteFiles': false,
          'confirmToken': rm1['confirmToken'],
        });
        expect(rm2['removedHash'], 'h_dl');
        expect(rm2['deleteFiles'], isFalse);
        expect(deletedCalls.last.$1, ['h_dl']);
        expect(deletedCalls.last.$2, isFalse);

        // 4. queue.remove 2-step with explicit flags headless.
        final q1 = await server.actionExecutor.execute('queue.remove', {
          'id': 55,
          'instanceId': 'radarr-1',
          'removeFromClient': false,
          'blocklist': true,
          'skipRedownload': true,
        });
        expect(q1['requiresConfirmation'], isTrue);
        expect(queueDeleteCalls, isEmpty);

        final q2 = await server.actionExecutor.execute('queue.remove', {
          'confirmToken': q1['confirmToken'],
        });
        expect(q2['confirmed'], isTrue);
        expect(queueDeleteCalls, [(55, false, true, true)]);
      },
    );

    test(
      'torrents.remove and torrents.delete refresh queue.list so a later read is not stale',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://127.0.0.1:7878',
          apiKey: 'k',
        );
        final qbit = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:pass',
        );
        final qbitService = _MockQBittorrentService();
        final movieRepo = _MockMovieRepository();
        var liveTorrents = [
          _torrent('h_keep', status: TorrentStatus.uploading, seedingTime: 60),
          _torrent('h_drop', status: TorrentStatus.downloading, seedingTime: 0),
          _torrent('h_bulk', status: TorrentStatus.downloading, seedingTime: 0),
        ];
        var liveQueue = [
          const QueueItem(
            id: 1,
            title: 'Keep',
            status: QueueStatus.downloading,
            protocol: 'torrent',
            sizeleft: 10,
            downloadId: 'h_keep',
          ),
          const QueueItem(
            id: 2,
            title: 'Drop',
            status: QueueStatus.downloading,
            protocol: 'torrent',
            sizeleft: 20,
            downloadId: 'h_drop',
          ),
          const QueueItem(
            id: 3,
            title: 'Bulk',
            status: QueueStatus.downloading,
            protocol: 'torrent',
            sizeleft: 30,
            downloadId: 'h_bulk',
          ),
        ];

        when(() => qbitService.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => qbitService.getTorrents(),
        ).thenAnswer((_) async => liveTorrents);
        when(
          () => qbitService.deleteTorrents(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
          ),
        ).thenAnswer((invocation) async {
          final hashes = invocation.positionalArguments.first as List<String>;
          liveTorrents = liveTorrents
              .where((torrent) => !hashes.contains(torrent.hash))
              .toList();
          liveQueue = liveQueue
              .where((item) => !hashes.contains(item.downloadId))
              .toList();
        });
        when(
          () => movieRepo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => QueueItems(
            page: 1,
            pageSize: 100,
            sortKey: 'timeleft',
            sortDirection: 'ascending',
            totalRecords: liveQueue.length,
            records: liveQueue,
          ),
        );

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([radarr, qbit]),
            ),
            settingsProvider.overrideWith(
              () => _FixedSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWithValue(qbitService),
            movieRepositoryForInstanceProvider(
              radarr,
            ).overrideWithValue(movieRepo),
          ],
        );
        addTearDown(container.dispose);
        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final before = await server.actionExecutor.execute('queue.list', {});
        expect(before['total'], 3);

        final removeStep1 = await server.actionExecutor.execute(
          'torrents.remove',
          {'hash': 'h_drop', 'deleteFiles': true},
        );
        await server.actionExecutor.execute('torrents.remove', {
          'confirmToken': removeStep1['confirmToken'],
        });
        final afterRemove = await server.actionExecutor.execute(
          'queue.list',
          {},
        );
        expect(afterRemove['total'], 2);

        final deleteStep1 = await server.actionExecutor.execute(
          'torrents.delete',
          {
            'hashes': ['h_bulk'],
          },
        );
        await server.actionExecutor.execute('torrents.delete', {
          'confirmToken': deleteStep1['confirmToken'],
          'seedingAction': 'deleteAll',
        });
        final afterDelete = await server.actionExecutor.execute(
          'queue.list',
          {},
        );
        expect(afterDelete['total'], 1);
      },
    );

    test(
      'torrents.delete step 2 rejects a torrent that fell below minimumSeedingDays until seedingAction is explicit without burning the confirmToken',
      () async {
        final qbit = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:pass',
        );
        final qbitService = _MockQBittorrentService();
        var liveTorrents = [
          _torrent(
            'h_fell',
            status: TorrentStatus.uploading,
            seedingTime: 30 * 86400,
          ),
          _torrent(
            'h_long',
            status: TorrentStatus.uploading,
            seedingTime: 40 * 86400,
          ),
        ];
        final deletedCalls = <(List<String>, bool)>[];

        when(() => qbitService.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => qbitService.getTorrents(),
        ).thenAnswer((_) async => liveTorrents);
        when(
          () => qbitService.deleteTorrents(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
          ),
        ).thenAnswer((invocation) async {
          final hashes = List<String>.from(
            invocation.positionalArguments.first as List,
          );
          final deleteFiles = invocation.namedArguments[#deleteFiles] as bool;
          deletedCalls.add((hashes, deleteFiles));
          liveTorrents = liveTorrents
              .where((t) => !hashes.contains(t.hash))
              .toList();
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([qbit]),
            ),
            settingsProvider.overrideWith(
              () => _FixedSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWithValue(qbitService),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
          settleDelay: (_) async {},
        );
        addTearDown(server.stop);

        // Step 1 sees both torrents above the threshold and issues a token
        // with an empty frozen below-threshold set.
        final step1 = await server.actionExecutor.execute('torrents.delete', {
          'hashes': ['h_fell', 'h_long'],
        });
        expect((step1['plan'] as Map)['requiresSeedingAction'], isFalse);
        expect(deletedCalls, isEmpty);

        // Before step 2, h_fell drops below minimumSeedingDays.
        liveTorrents = [
          _torrent('h_fell', status: TorrentStatus.uploading, seedingTime: 60),
          liveTorrents.firstWhere((t) => t.hash == 'h_long'),
        ];

        // No explicit seedingAction: reject with a typed error and do NOT
        // consume the token or delete anything.
        await expectLater(
          () => server.actionExecutor.execute('torrents.delete', {
            'hashes': ['h_fell', 'h_long'],
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.invalidParams)
                .having(
                  (e) => e.details?['requiresSeedingAction'],
                  'requiresSeedingAction',
                  isTrue,
                )
                .having(
                  (e) => (e.details?['newBelowThresholdHashes'] as List?)
                      ?.contains('h_fell'),
                  'newBelowThresholdHashes',
                  isTrue,
                ),
          ),
        );
        expect(deletedCalls, isEmpty);

        // The same token still works once an explicit decision is supplied;
        // keepBelowThreshold protects both the frozen and newly-below hashes.
        final step2 = await server.actionExecutor.execute('torrents.delete', {
          'hashes': ['h_fell', 'h_long'],
          'confirmToken': step1['confirmToken'],
          'seedingAction': 'keepBelowThreshold',
        });
        expect(step2['deletedHashes'], ['h_long']);
        expect(step2['keptHashes'], ['h_fell']);
        expect(deletedCalls, hasLength(1));
        expect(deletedCalls.single.$1, ['h_long']);
        expect(deletedCalls.single.$2, isTrue);
      },
    );
    test('translates upstream ApiErrors into typed AgentErrors', () async {
      final instanceRepo = _MockInstanceRepository();
      when(() => instanceRepo.getTags(any())).thenAnswer((_) async => const []);

      final container = ProviderContainer(
        overrides: [
          instanceRepositoryProvider.overrideWithValue(instanceRepo),
          credentialVaultProvider.overrideWithValue(
            CredentialVault(MemoryVaultKeyStore()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final server = AgentServer(
        container: container,
        routerResolver: () => null,
        enableSemantics: false,
      );
      addTearDown(server.stop);

      Future<AgentError> run(Object error) async {
        when(() => instanceRepo.getSystemStatus(any())).thenThrow(error);
        try {
          await server.actionExecutor.execute('instances.add', {
            'type': 'radarr',
            'label': 'Failure Radarr',
            'url': 'http://127.0.0.1:7878',
            'apiKey': 'secret',
          });
          fail('Expected action to fail with $error');
        } on AgentError catch (typed) {
          return typed;
        }
      }

      final connection = await run(const ConnectionError('connection refused'));
      expect(connection.statusCode, 502);
      expect(connection.code, AgentErrorCode.actionFailed);
      expect(connection.retryable, isTrue);

      final timeout = await run(const TimeoutError('timed out'));
      expect(timeout.statusCode, 504);
      expect(timeout.code, AgentErrorCode.timeout);
      expect(timeout.retryable, isTrue);

      final serverError = await run(const ServerError('internal error'));
      expect(serverError.statusCode, 502);
      expect(serverError.code, AgentErrorCode.actionFailed);
      expect(serverError.retryable, isFalse);

      final unauthorized = await run(
        const UnauthorizedError('upstream rejected credentials'),
      );
      expect(unauthorized.statusCode, 502);
      expect(unauthorized.code, AgentErrorCode.upstreamUnauthorized);
      expect(unauthorized.retryable, isFalse);
    });

    test(
      'torrents.pause and resume normalize hashes and reject missing ones',
      () async {
        final qbit = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:pass',
        );
        final qbitService = _MockQBittorrentService();
        var liveTorrents = [
          _torrent('abc123', status: TorrentStatus.downloading, seedingTime: 0),
        ];
        final pauseCalls = <List<String>>[];
        final resumeCalls = <List<String>>[];

        when(() => qbitService.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => qbitService.getTorrents(),
        ).thenAnswer((_) async => liveTorrents);
        when(() => qbitService.pauseTorrents(any())).thenAnswer((
          invocation,
        ) async {
          final hashes = List<String>.from(
            invocation.positionalArguments.first as List,
          );
          pauseCalls.add(hashes);
          liveTorrents = [
            for (final torrent in liveTorrents)
              if (hashes.contains(torrent.hash))
                _torrent(
                  torrent.hash,
                  status: TorrentStatus.pausedDL,
                  seedingTime: torrent.seedingTime,
                )
              else
                torrent,
          ];
        });
        when(() => qbitService.resumeTorrents(any())).thenAnswer((
          invocation,
        ) async {
          final hashes = List<String>.from(
            invocation.positionalArguments.first as List,
          );
          resumeCalls.add(hashes);
          liveTorrents = [
            for (final torrent in liveTorrents)
              if (hashes.contains(torrent.hash))
                _torrent(
                  torrent.hash,
                  status: TorrentStatus.downloading,
                  seedingTime: torrent.seedingTime,
                )
              else
                torrent,
          ];
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([qbit]),
            ),
            qbittorrentServiceProvider.overrideWithValue(qbitService),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
          settleDelay: (_) async {},
        );
        addTearDown(server.stop);

        final paused = await server.actionExecutor.execute('torrents.pause', {
          'hashes': ['ABC123'],
        });
        expect(paused['hashes'], ['abc123']);
        expect(paused['settled'], isTrue);
        expect(pauseCalls, [
          ['abc123'],
        ]);

        final resumed = await server.actionExecutor.execute('torrents.resume', {
          'hashes': ['ABC123'],
        });
        expect(resumed['hashes'], ['abc123']);
        expect(resumed['settled'], isTrue);
        expect(resumeCalls, [
          ['abc123'],
        ]);

        await expectLater(
          () => server.actionExecutor.execute('torrents.pause', {
            'hashes': ['ABC123', 'missing'],
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.notFound)
                .having(
                  (e) => (e.details?['missingHashes'] as List?)?.contains(
                    'missing',
                  ),
                  'missingHashes',
                  isTrue,
                ),
          ),
        );
        expect(pauseCalls, hasLength(1));
      },
    );

    test(
      'torrents.remove step 2 revalidates existence and seeding warning before consuming the token',
      () async {
        final qbit = Instance(
          id: 'qbit-1',
          type: InstanceType.qbittorrent,
          label: 'qBit',
          url: 'http://127.0.0.1:8080',
          apiKey: 'admin:pass',
        );
        final qbitService = _MockQBittorrentService();
        var liveTorrents = [
          _torrent(
            'racehash',
            status: TorrentStatus.uploading,
            seedingTime: 40 * 86400,
          ),
        ];
        final deletedCalls = <(List<String>, bool)>[];

        when(() => qbitService.allowAuthenticationRetry()).thenReturn(null);
        when(
          () => qbitService.getTorrents(),
        ).thenAnswer((_) async => liveTorrents);
        when(
          () => qbitService.deleteTorrents(
            any(),
            deleteFiles: any(named: 'deleteFiles'),
          ),
        ).thenAnswer((invocation) async {
          final hashes = List<String>.from(
            invocation.positionalArguments.first as List,
          );
          final deleteFiles = invocation.namedArguments[#deleteFiles] as bool;
          deletedCalls.add((hashes, deleteFiles));
          liveTorrents = liveTorrents
              .where((t) => !hashes.contains(t.hash))
              .toList();
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([qbit]),
            ),
            settingsProvider.overrideWith(
              () => _FixedSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWithValue(qbitService),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute('torrents.remove', {
          'hash': 'RACEHASH',
          'deleteFiles': true,
        });
        expect(step1['requiresConfirmation'], isTrue);
        expect((step1['plan'] as Map)['needsSeedingWarning'], isFalse);
        final token = step1['confirmToken'];

        // Torrent drops below the seeding threshold before step 2.
        liveTorrents = [
          _torrent(
            'racehash',
            status: TorrentStatus.uploading,
            seedingTime: 60,
          ),
        ];
        await expectLater(
          () => server.actionExecutor.execute('torrents.remove', {
            'hash': 'racehash',
            'deleteFiles': true,
            'confirmToken': token,
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.invalidParams)
                .having(
                  (e) => e.details?['needsSeedingWarning'],
                  'needsSeedingWarning',
                  isTrue,
                )
                .having(
                  (e) => e.details?['requiresNewConfirmation'],
                  'requiresNewConfirmation',
                  isTrue,
                ),
          ),
        );
        expect(deletedCalls, isEmpty);

        // Torrent disappears before step 2.
        liveTorrents = [];
        await expectLater(
          () => server.actionExecutor.execute('torrents.remove', {
            'hash': 'racehash',
            'deleteFiles': true,
            'confirmToken': token,
          }),
          throwsA(
            isA<AgentError>()
                .having((e) => e.code, 'code', AgentErrorCode.notFound)
                .having(
                  (e) => (e.details?['missingHashes'] as List?)?.contains(
                    'racehash',
                  ),
                  'missingHashes',
                  isTrue,
                ),
          ),
        );
        expect(deletedCalls, isEmpty);

        // A fresh step 1 issued below the threshold warns and then deletes.
        liveTorrents = [
          _torrent(
            'racehash',
            status: TorrentStatus.uploading,
            seedingTime: 60,
          ),
        ];
        final freshStep1 = await server.actionExecutor.execute(
          'torrents.remove',
          {'hash': 'racehash', 'deleteFiles': true},
        );
        expect((freshStep1['plan'] as Map)['needsSeedingWarning'], isTrue);
        final freshStep2 = await server.actionExecutor
            .execute('torrents.remove', {
              'hash': 'racehash',
              'deleteFiles': true,
              'confirmToken': freshStep1['confirmToken'],
            });
        expect(freshStep2['confirmed'], isTrue);
        expect(freshStep2['removedHash'], 'racehash');
        expect(deletedCalls, hasLength(1));
        expect(deletedCalls.single.$1, ['racehash']);
        expect(deletedCalls.single.$2, isTrue);
      },
    );

    test(
      'catalog and executor agree on history.list pageSize default and reject unknown keys',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://127.0.0.1:7878',
          apiKey: 'k',
        );
        final movieRepo = _MockMovieRepository();
        int? capturedPageSize;
        when(
          () => movieRepo.getHistory(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
            eventType: any(named: 'eventType'),
            includeMovie: any(named: 'includeMovie'),
          ),
        ).thenAnswer((invocation) async {
          capturedPageSize = invocation.namedArguments[#pageSize] as int;
          return HistoryPage(
            page: 1,
            pageSize: capturedPageSize!,
            totalRecords: 0,
            records: const [],
          );
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier([radarr]),
            ),
            movieRepositoryForInstanceProvider(
              radarr,
            ).overrideWithValue(movieRepo),
          ],
        );
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        await server.actionExecutor.execute('history.list', const {});
        final historyAction = agentActionCatalog.firstWhere(
          (action) => action['name'] == 'history.list',
        );
        final schema = historyAction['inputSchema'] as Map;
        final properties = schema['properties'] as Map;
        final catalogDefault = (properties['pageSize'] as Map)['default'];
        expect(catalogDefault, 25);
        expect(capturedPageSize, catalogDefault);

        for (final action in agentActionCatalog) {
          final name = action['name'] as String;
          await expectLater(
            () => server.actionExecutor.execute(name, const {
              'unexpectedParameter': true,
            }),
            throwsA(
              isA<AgentError>().having(
                (e) => e.code,
                'code',
                AgentErrorCode.invalidParams,
              ),
            ),
            reason: 'Unknown keys must be rejected for $name',
          );
        }
      },
    );
  });

  group('activity.subtab & navigate.route', () {
    test(
      'visibleActivitySubtabs and activitySubtabIndex share exact ordering',
      () {
        expect(
          visibleActivitySubtabs(showsTorrents: false, showsWatching: false),
          [ActivitySubtab.queue, ActivitySubtab.history],
        );
        expect(
          activitySubtabIndex(
            ActivitySubtab.torrents,
            showsTorrents: false,
            showsWatching: false,
          ),
          isNull,
        );
        expect(
          activitySubtabIndex(
            ActivitySubtab.watching,
            showsTorrents: true,
            showsWatching: true,
          ),
          3,
        );
        expect(
          activitySubtabIndex(
            ActivitySubtab.watching,
            showsTorrents: false,
            showsWatching: true,
          ),
          2,
        );
      },
    );

    testWidgets(
      'activity.subtab switches tabs by name and returns subtabUnavailable when absent',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/movies',
          routes: [
            GoRoute(
              path: '/movies',
              builder: (_, _) => const Scaffold(body: Text('Movies')),
            ),
            GoRoute(
              path: '/activity',
              builder: (_, _) => const ActivityScreen(),
            ),
          ],
        );
        addTearDown(router.dispose);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _MutableInstancesNotifier(const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final server = AgentServer(
          container: container,
          routerResolver: () => router,
          enableSemantics: false,
          initialFirstFrameRendered: true,
          frameWaiter: () async {},
        );
        addTearDown(server.stop);

        // /player is rejected by navigate.route.
        await expectLater(
          () => server.actionExecutor.execute('navigate.route', {
            'route': '/player',
          }),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.forbiddenRoute,
            ),
          ),
        );

        // Navigate to /activity and switch to history subtab.
        router.go('/activity');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final switched = await server.actionExecutor.execute(
          'activity.subtab',
          {'subtab': 'history'},
        );
        await tester.pump();
        expect(switched['subtab'], 'history');
        expect(switched['index'], 1);

        // Requesting unavailable torrents subtab returns typed subtabUnavailable.
        await expectLater(
          () => server.actionExecutor.execute('activity.subtab', {
            'subtab': 'torrents',
          }),
          throwsA(
            isA<AgentError>().having(
              (e) => e.code,
              'code',
              AgentErrorCode.subtabUnavailable,
            ),
          ),
        );

        // Dispose widget tree and container so QueueNotifier's periodic timer is
        // cancelled before FakeAsync invariant checks run.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await server.stop();
        container.dispose();
        await tester.pump();
      },
    );
  });
}
