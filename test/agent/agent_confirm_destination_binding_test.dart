import 'dart:async';

import 'package:arrmate/agent/agent_error.dart';
import 'package:arrmate/agent/agent_server.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/data/api/qbittorrent_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/repositories.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/settings_provider.dart';
import 'package:arrmate/presentation/screens/activity/providers/activity_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockQBittorrentService extends Mock implements QBittorrentService {}

class _MockMovieRepository extends Mock implements MovieRepository {}

class _EditableInstancesNotifier extends InstancesNotifier {
  final List<Instance> _initial;
  final Map<InstanceType, String> _initialSelected;

  _EditableInstancesNotifier(this._initial, [this._initialSelected = const {}]);

  @override
  InstancesState build() {
    return InstancesState(
      instances: _initial,
      selectedInstanceIds: _initialSelected,
      isLoading: false,
    );
  }

  void replaceForTest(List<Instance> next) {
    state = state.copyWith(instances: next);
  }

  void selectForTest(InstanceType type, String id) {
    state = state.copyWith(
      selectedInstanceIds: {...state.selectedInstanceIds, type: id},
    );
  }
}

class _MutableSettingsNotifier extends SettingsNotifier {
  final SettingsState _initial;

  _MutableSettingsNotifier(this._initial);

  @override
  SettingsState build() => _initial;

  void updateMinimumSeedingDaysForTest(int days) {
    state = state.copyWith(minimumSeedingDays: days);
  }
}

Torrent _torrent(
  String hash, {
  TorrentStatus status = TorrentStatus.uploading,
  int seedingTime = 30 * 86400,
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
  );
}

QueueItems _queueItems(
  int id, {
  String title = 'Dune',
  String? downloadId,
  int? movieId,
}) {
  return QueueItems(
    page: 1,
    pageSize: 20,
    sortKey: 'timeleft',
    sortDirection: 'ascending',
    totalRecords: 1,
    records: [
      QueueItem(
        id: id,
        title: title,
        movieId: movieId,
        downloadId: downloadId,
        status: QueueStatus.downloading,
        protocol: 'torrent',
        sizeleft: 50,
      ),
    ],
  );
}

void _stubQueueDelete(MovieRepository repo, List<int> calls) {
  when(
    () => repo.getQueue(
      page: any(named: 'page'),
      pageSize: any(named: 'pageSize'),
    ),
  ).thenAnswer((_) async => _queueItems(55));
  when(
    () => repo.deleteQueueItem(
      any(),
      removeFromClient: any(named: 'removeFromClient'),
      blocklist: any(named: 'blocklist'),
      skipRedownload: any(named: 'skipRedownload'),
    ),
  ).thenAnswer((invocation) async {
    calls.add(invocation.positionalArguments.first as int);
  });
}

void _stubQbitDelete(QBittorrentService service, List<String> deletedHashes) {
  when(() => service.allowAuthenticationRetry()).thenReturn(null);
  when(
    () => service.deleteTorrents(any(), deleteFiles: any(named: 'deleteFiles')),
  ).thenAnswer((invocation) async {
    final hashes = List<String>.from(
      invocation.positionalArguments.first as List,
    );
    deletedHashes.addAll(hashes);
  });
}

Matcher _isMismatch() {
  return isA<AgentError>().having(
    (e) => e.code,
    'code',
    AgentErrorCode.confirmTokenMismatch,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P1: confirmation bound to effective destination configuration', () {
    test(
      'queue.remove rejects URL edit on same instance ID with equal queue IDs on two servers until fresh confirmation',
      () async {
        final radarrA = Instance(
          id: 'radarr-shared',
          type: InstanceType.radarr,
          label: 'Radarr A',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final radarrB = Instance(
          id: 'radarr-shared',
          type: InstanceType.radarr,
          label: 'Radarr B',
          url: 'http://10.0.0.2:7878',
          apiKey: 'key-b',
        );
        final repoA = _MockMovieRepository();
        final repoB = _MockMovieRepository();
        final deletesA = <int>[];
        final deletesB = <int>[];
        _stubQueueDelete(repoA, deletesA);
        _stubQueueDelete(repoB, deletesB);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([radarrA]),
            ),
            movieRepositoryForInstanceProvider(
              radarrA,
            ).overrideWithValue(repoA),
            movieRepositoryForInstanceProvider(
              radarrB,
            ).overrideWithValue(repoB),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute('queue.remove', {
          'id': 55,
          'instanceId': 'radarr-shared',
          'removeFromClient': true,
          'blocklist': false,
          'skipRedownload': false,
        });
        expect(step1['requiresConfirmation'], isTrue);

        // Edit the instance config in place, preserving the local ID.
        instancesNotifier.replaceForTest([radarrB]);

        await expectLater(
          () => server.actionExecutor.execute('queue.remove', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(deletesA, isEmpty);
        expect(deletesB, isEmpty);

        // Token was burned: replaying it after switching back also fails.
        instancesNotifier.replaceForTest([radarrA]);
        await expectLater(
          () => server.actionExecutor.execute('queue.remove', {
            'id': 55,
            'instanceId': 'radarr-shared',
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(deletesA, isEmpty);
        expect(deletesB, isEmpty);

        // Switch back to server B and use a fresh confirmation: only B is hit.
        instancesNotifier.replaceForTest([radarrB]);
        final freshStep1 = await server.actionExecutor.execute('queue.remove', {
          'id': 55,
          'instanceId': 'radarr-shared',
          'removeFromClient': true,
          'blocklist': false,
          'skipRedownload': false,
        });
        final freshStep2 = await server.actionExecutor.execute('queue.remove', {
          'confirmToken': freshStep1['confirmToken'],
        });
        expect(freshStep2['confirmed'], isTrue);
        expect(deletesA, isEmpty);
        expect(deletesB, [55]);
      },
    );

    test(
      'torrents.remove rejects URL edit on same qBittorrent instance ID with equal hash until fresh confirmation',
      () async {
        final qbitA = Instance(
          id: 'qbit-shared',
          type: InstanceType.qbittorrent,
          label: 'Qbit A',
          url: 'http://10.0.0.1:8080',
          apiKey: 'admin:passA',
        );
        final qbitB = qbitA.copyWith(
          label: 'Qbit B',
          url: 'http://10.0.0.2:8080',
          apiKey: 'admin:passB',
        );
        final hash = 'c' * 40;
        final serviceA = _MockQBittorrentService();
        final serviceB = _MockQBittorrentService();
        final deletedA = <String>[];
        final deletedB = <String>[];
        when(
          () => serviceA.getTorrents(),
        ).thenAnswer((_) async => [_torrent(hash)]);
        when(
          () => serviceB.getTorrents(),
        ).thenAnswer((_) async => [_torrent(hash)]);
        _stubQbitDelete(serviceA, deletedA);
        _stubQbitDelete(serviceB, deletedB);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([qbitA]),
            ),
            settingsProvider.overrideWith(
              () => _MutableSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWith((ref) {
              final current = ref.watch(currentQBittorrentInstanceProvider);
              return current?.url == qbitB.url ? serviceB : serviceA;
            }),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute('torrents.remove', {
          'hash': hash,
          'deleteFiles': true,
        });

        instancesNotifier.replaceForTest([qbitB]);
        await expectLater(
          () => server.actionExecutor.execute('torrents.remove', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(deletedA, isEmpty);
        expect(deletedB, isEmpty);

        final freshStep1 = await server.actionExecutor.execute(
          'torrents.remove',
          {'hash': hash, 'deleteFiles': true},
        );
        final freshStep2 = await server.actionExecutor.execute(
          'torrents.remove',
          {'confirmToken': freshStep1['confirmToken']},
        );
        expect(freshStep2['confirmed'], isTrue);
        expect(deletedA, isEmpty);
        expect(deletedB, [hash]);
      },
    );

    test(
      'torrents.delete rejects URL edit on same qBittorrent instance ID with equal hash until fresh confirmation',
      () async {
        final qbitA = Instance(
          id: 'qbit-shared',
          type: InstanceType.qbittorrent,
          label: 'Qbit A',
          url: 'http://10.0.0.1:8080',
          apiKey: 'admin:passA',
        );
        final qbitB = qbitA.copyWith(
          label: 'Qbit B',
          url: 'http://10.0.0.2:8080',
          apiKey: 'admin:passB',
        );
        final hash = 'd' * 40;
        final serviceA = _MockQBittorrentService();
        final serviceB = _MockQBittorrentService();
        final deletedA = <String>[];
        final deletedB = <String>[];
        when(
          () => serviceA.getTorrents(),
        ).thenAnswer((_) async => [_torrent(hash)]);
        when(
          () => serviceB.getTorrents(),
        ).thenAnswer((_) async => [_torrent(hash)]);
        _stubQbitDelete(serviceA, deletedA);
        _stubQbitDelete(serviceB, deletedB);

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([qbitA]),
            ),
            settingsProvider.overrideWith(
              () => _MutableSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWith((ref) {
              final current = ref.watch(currentQBittorrentInstanceProvider);
              return current?.url == qbitB.url ? serviceB : serviceA;
            }),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute('torrents.delete', {
          'hashes': [hash],
        });

        instancesNotifier.replaceForTest([qbitB]);
        await expectLater(
          () => server.actionExecutor.execute('torrents.delete', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(deletedA, isEmpty);
        expect(deletedB, isEmpty);

        final freshStep1 = await server.actionExecutor.execute(
          'torrents.delete',
          {
            'hashes': [hash],
          },
        );
        final freshStep2 = await server.actionExecutor.execute(
          'torrents.delete',
          {'confirmToken': freshStep1['confirmToken']},
        );
        expect(freshStep2['confirmed'], isTrue);
        expect(deletedA, isEmpty);
        expect(deletedB, [hash]);
      },
    );
  });

  group('P2: step 2 revalidates effective config after torrent I/O', () {
    for (final action in ['torrents.remove', 'torrents.delete']) {
      test(
        '$action rejects and invalidates token when minimumSeedingDays rises during pending torrent read',
        () async {
          final qbit = Instance(
            id: 'qbit-1',
            type: InstanceType.qbittorrent,
            label: 'Qbit 1',
            url: 'http://127.0.0.1:8080',
            apiKey: 'admin:pass',
          );
          final hash = 'e' * 40;
          // 25 days is above min 20 (step 1) but below min 35 (after change).
          final torrent = _torrent(hash, seedingTime: 25 * 86400);
          final service = _MockQBittorrentService();
          final deleted = <String>[];
          _stubQbitDelete(service, deleted);

          var getTorrentsCalls = 0;
          final pendingReads = <Completer<List<Torrent>>>[];
          final pendingStarted = Completer<void>();
          when(() => service.getTorrents()).thenAnswer((_) {
            getTorrentsCalls++;
            if (getTorrentsCalls == 1) return Future.value([torrent]);
            final completer = Completer<List<Torrent>>();
            pendingReads.add(completer);
            if (!pendingStarted.isCompleted) pendingStarted.complete();
            return completer.future;
          });

          late _MutableSettingsNotifier settingsNotifier;
          final container = ProviderContainer(
            overrides: [
              instancesProvider.overrideWith(
                () => _EditableInstancesNotifier([qbit]),
              ),
              settingsProvider.overrideWith(() {
                settingsNotifier = _MutableSettingsNotifier(
                  const SettingsState(minimumSeedingDays: 20),
                );
                return settingsNotifier;
              }),
              qbittorrentServiceProvider.overrideWithValue(service),
            ],
          );
          addTearDown(container.dispose);

          final server = AgentServer(
            container: container,
            routerResolver: () => null,
            enableSemantics: false,
          );
          addTearDown(server.stop);

          final step1 = await server.actionExecutor.execute(action, {
            if (action == 'torrents.remove') 'hash': hash else 'hashes': [hash],
            if (action == 'torrents.remove') 'deleteFiles': true,
          });
          final token = step1['confirmToken'] as String;
          final step2Future = server.actionExecutor.execute(action, {
            'confirmToken': token,
          });
          await pendingStarted.future.timeout(const Duration(seconds: 5));
          settingsNotifier.updateMinimumSeedingDaysForTest(35);
          final expectation = expectLater(step2Future, throwsA(_isMismatch()));
          pendingReads.single.complete([torrent]);
          await expectation;

          expect(deleted, isEmpty);
          expect(server.confirmStore.pendingCount, 0);
          expect(container.read(settingsProvider).minimumSeedingDays, 35);

          // Token is burned: retrying with the original minimum also fails.
          settingsNotifier.updateMinimumSeedingDaysForTest(20);
          await expectLater(
            () =>
                server.actionExecutor.execute(action, {'confirmToken': token}),
            throwsA(_isMismatch()),
          );
          expect(deleted, isEmpty);
        },
      );

      test(
        '$action rejects and invalidates token when active instance changes during pending torrent read',
        () async {
          final qbit1 = Instance(
            id: 'qbit-1',
            type: InstanceType.qbittorrent,
            label: 'Qbit 1',
            url: 'http://10.0.0.1:8080',
            apiKey: 'admin:pass1',
          );
          final qbit2 = Instance(
            id: 'qbit-2',
            type: InstanceType.qbittorrent,
            label: 'Qbit 2',
            url: 'http://10.0.0.2:8080',
            apiKey: 'admin:pass2',
          );
          final hash = 'f' * 40;
          final torrent = _torrent(hash);
          final service1 = _MockQBittorrentService();
          final service2 = _MockQBittorrentService();
          final deleted1 = <String>[];
          final deleted2 = <String>[];
          _stubQbitDelete(service1, deleted1);
          _stubQbitDelete(service2, deleted2);
          when(() => service2.getTorrents()).thenAnswer((_) async => [torrent]);

          var service1Calls = 0;
          final pendingReads = <Completer<List<Torrent>>>[];
          final pendingStarted = Completer<void>();
          when(() => service1.getTorrents()).thenAnswer((_) {
            service1Calls++;
            if (service1Calls == 1) return Future.value([torrent]);
            final completer = Completer<List<Torrent>>();
            pendingReads.add(completer);
            if (!pendingStarted.isCompleted) pendingStarted.complete();
            return completer.future;
          });

          final container = ProviderContainer(
            overrides: [
              instancesProvider.overrideWith(
                () => _EditableInstancesNotifier(
                  [qbit1, qbit2],
                  {InstanceType.qbittorrent: qbit1.id},
                ),
              ),
              settingsProvider.overrideWith(
                () => _MutableSettingsNotifier(
                  const SettingsState(minimumSeedingDays: 20),
                ),
              ),
              qbittorrentServiceProvider.overrideWith((ref) {
                final current = ref.watch(currentQBittorrentInstanceProvider);
                return current?.id == qbit2.id ? service2 : service1;
              }),
            ],
          );
          final instancesNotifier =
              container.read(instancesProvider.notifier)
                  as _EditableInstancesNotifier;
          addTearDown(container.dispose);

          final server = AgentServer(
            container: container,
            routerResolver: () => null,
            enableSemantics: false,
          );
          addTearDown(server.stop);

          final step1 = await server.actionExecutor.execute(action, {
            if (action == 'torrents.remove') 'hash': hash else 'hashes': [hash],
            if (action == 'torrents.remove') 'deleteFiles': true,
          });
          final token = step1['confirmToken'] as String;

          final step2Future = server.actionExecutor.execute(action, {
            'confirmToken': token,
          });
          await pendingStarted.future.timeout(const Duration(seconds: 5));
          instancesNotifier.selectForTest(InstanceType.qbittorrent, qbit2.id);
          final expectation = expectLater(step2Future, throwsA(_isMismatch()));
          pendingReads.single.complete([torrent]);
          await expectation;

          expect(deleted1, isEmpty);
          expect(deleted2, isEmpty);
          expect(server.confirmStore.pendingCount, 0);

          await expectLater(
            () =>
                server.actionExecutor.execute(action, {'confirmToken': token}),
            throwsA(_isMismatch()),
          );
          expect(deleted1, isEmpty);
          expect(deleted2, isEmpty);
        },
      );
    }

    test(
      'torrents.remove rejects and burns token when same instance URL changes during pending torrent read',
      () async {
        final qbitA = Instance(
          id: 'qbit-shared',
          type: InstanceType.qbittorrent,
          label: 'Qbit',
          url: 'http://10.0.0.1:8080',
          apiKey: 'admin:pass',
        );
        final qbitB = qbitA.copyWith(url: 'http://10.0.0.99:8080');
        final hash = '1' * 40;
        final torrent = _torrent(hash);
        final service = _MockQBittorrentService();
        final deleted = <String>[];
        _stubQbitDelete(service, deleted);

        var getTorrentsCalls = 0;
        final pendingReads = <Completer<List<Torrent>>>[];
        final pendingStarted = Completer<void>();
        when(() => service.getTorrents()).thenAnswer((_) {
          getTorrentsCalls++;
          if (getTorrentsCalls == 1) return Future.value([torrent]);
          final completer = Completer<List<Torrent>>();
          pendingReads.add(completer);
          if (!pendingStarted.isCompleted) pendingStarted.complete();
          return completer.future;
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([qbitA]),
            ),
            settingsProvider.overrideWith(
              () => _MutableSettingsNotifier(
                const SettingsState(minimumSeedingDays: 20),
              ),
            ),
            qbittorrentServiceProvider.overrideWithValue(service),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);

        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute('torrents.remove', {
          'hash': hash,
          'deleteFiles': true,
        });
        final step2Future = server.actionExecutor.execute('torrents.remove', {
          'confirmToken': step1['confirmToken'],
        });
        await pendingStarted.future.timeout(const Duration(seconds: 5));
        instancesNotifier.replaceForTest([qbitB]);
        final expectation = expectLater(step2Future, throwsA(_isMismatch()));
        pendingReads.single.complete([torrent]);
        await expectation;

        expect(deleted, isEmpty);
        expect(server.confirmStore.pendingCount, 0);
      },
    );
  });

  group('P1: queue.remove confirmation requires a fresh destination read', () {
    const removeParams = {
      'id': 55,
      'instanceId': 'radarr-1',
      'removeFromClient': true,
      'blocklist': false,
      'skipRedownload': false,
    };

    Future<
      ({
        ProviderContainer container,
        AgentServer server,
        _MockMovieRepository repo,
        List<int> deletes,
        _EditableInstancesNotifier instances,
      })
    >
    startQueueServer({
      required Instance radarr,
      required _MockMovieRepository repo,
    }) async {
      final deletes = <int>[];
      when(
        () => repo.deleteQueueItem(
          any(),
          removeFromClient: any(named: 'removeFromClient'),
          blocklist: any(named: 'blocklist'),
          skipRedownload: any(named: 'skipRedownload'),
        ),
      ).thenAnswer((invocation) async {
        deletes.add(invocation.positionalArguments.first as int);
      });

      final container = ProviderContainer(
        overrides: [
          instancesProvider.overrideWith(
            () => _EditableInstancesNotifier([radarr]),
          ),
          movieRepositoryForInstanceProvider(radarr).overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final server = AgentServer(
        container: container,
        routerResolver: () => null,
        enableSemantics: false,
      );
      addTearDown(server.stop);
      return (
        container: container,
        server: server,
        repo: repo,
        deletes: deletes,
        instances:
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier,
      );
    }

    test(
      'does not issue confirmation or delete when the destination queue read fails',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final repo = _MockMovieRepository();
        when(
          () => repo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenThrow(const ConnectionError('offline'));
        final env = await startQueueServer(radarr: radarr, repo: repo);

        await expectLater(
          () => env.server.actionExecutor.execute('queue.remove', removeParams),
          throwsA(isA<AgentError>()),
        );
        expect(env.server.confirmStore.pendingCount, 0);
        expect(env.deletes, isEmpty);
      },
    );

    test(
      'does not issue confirmation or delete from stale queueProvider data after a failed refresh',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final repo = _MockMovieRepository();
        var queueShouldFail = false;
        when(
          () => repo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) async {
          if (queueShouldFail) {
            throw const ConnectionError('offline');
          }
          return _queueItems(55, downloadId: 'hash-a', movieId: 11);
        });
        final env = await startQueueServer(radarr: radarr, repo: repo);
        final subscription = env.container.listen(queueProvider, (_, _) {});
        addTearDown(subscription.close);

        final loaded = await env.container.read(queueProvider.future);
        expect(loaded.single.id, 55);

        queueShouldFail = true;
        await env.container.read(queueProvider.notifier).refresh();
        expect(env.container.read(queueProvider).valueOrNull?.single.id, 55);
        expect(env.container.read(queueFailuresProvider), isNotEmpty);

        await expectLater(
          () => env.server.actionExecutor.execute('queue.remove', removeParams),
          throwsA(isA<AgentError>()),
        );
        expect(env.server.confirmStore.pendingCount, 0);
        expect(env.deletes, isEmpty);
      },
    );

    test(
      'does not issue confirmation when destination config changes during the stage 1 queue read',
      () async {
        final radarrA = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr A',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final radarrB = radarrA.copyWith(
          label: 'Radarr B',
          url: 'http://10.0.0.2:7878',
          apiKey: 'key-b',
        );
        final repoA = _MockMovieRepository();
        final repoB = _MockMovieRepository();
        final pendingRead = Completer<QueueItems>();
        final pendingStarted = Completer<void>();
        when(
          () => repoA.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) {
          if (!pendingStarted.isCompleted) pendingStarted.complete();
          return pendingRead.future;
        });
        when(
          () => repoB.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => _queueItems(55, downloadId: 'hash-b', movieId: 22),
        );

        final deletesA = <int>[];
        final deletesB = <int>[];
        _stubQueueDelete(repoA, deletesA);
        _stubQueueDelete(repoB, deletesB);
        when(
          () => repoA.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) {
          if (!pendingStarted.isCompleted) pendingStarted.complete();
          return pendingRead.future;
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([radarrA]),
            ),
            movieRepositoryForInstanceProvider(
              radarrA,
            ).overrideWithValue(repoA),
            movieRepositoryForInstanceProvider(
              radarrB,
            ).overrideWithValue(repoB),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);
        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1Future = server.actionExecutor.execute(
          'queue.remove',
          removeParams,
        );
        await pendingStarted.future.timeout(const Duration(seconds: 5));
        instancesNotifier.replaceForTest([radarrB]);
        final expectation = expectLater(
          step1Future,
          throwsA(isA<AgentError>()),
        );
        pendingRead.complete(
          _queueItems(55, downloadId: 'hash-a', movieId: 11),
        );
        await expectation;

        expect(server.confirmStore.pendingCount, 0);
        expect(deletesA, isEmpty);
        expect(deletesB, isEmpty);
      },
    );

    test(
      'rejects stage 2 and does not delete when the live queue item identity no longer matches the plan',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final repo = _MockMovieRepository();
        var liveQueue = _queueItems(
          55,
          title: 'Dune',
          downloadId: 'hash-a',
          movieId: 11,
        );
        when(
          () => repo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) async => liveQueue);
        final env = await startQueueServer(radarr: radarr, repo: repo);

        final step1 = await env.server.actionExecutor.execute(
          'queue.remove',
          removeParams,
        );
        expect(step1['requiresConfirmation'], isTrue);

        liveQueue = _queueItems(
          55,
          title: 'Arrival',
          downloadId: 'hash-b',
          movieId: 22,
        );
        await expectLater(
          () => env.server.actionExecutor.execute('queue.remove', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(env.deletes, isEmpty);
        expect(env.server.confirmStore.pendingCount, 0);

        await expectLater(
          () => env.server.actionExecutor.execute('queue.remove', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(_isMismatch()),
        );
        expect(env.deletes, isEmpty);
      },
    );

    test(
      'does not delete when the stage 2 destination queue read fails',
      () async {
        final radarr = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final repo = _MockMovieRepository();
        var queueShouldFail = false;
        when(
          () => repo.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) async {
          if (queueShouldFail) {
            throw const ConnectionError('offline');
          }
          return _queueItems(55, downloadId: 'hash-a', movieId: 11);
        });
        final env = await startQueueServer(radarr: radarr, repo: repo);

        final step1 = await env.server.actionExecutor.execute(
          'queue.remove',
          removeParams,
        );
        queueShouldFail = true;
        await expectLater(
          () => env.server.actionExecutor.execute('queue.remove', {
            'confirmToken': step1['confirmToken'],
          }),
          throwsA(isA<AgentError>()),
        );
        expect(env.deletes, isEmpty);
      },
    );

    test(
      'rejects stage 2 when destination config changes during the pending queue revalidation read',
      () async {
        final radarrA = Instance(
          id: 'radarr-1',
          type: InstanceType.radarr,
          label: 'Radarr A',
          url: 'http://10.0.0.1:7878',
          apiKey: 'key-a',
        );
        final radarrB = radarrA.copyWith(
          label: 'Radarr B',
          url: 'http://10.0.0.2:7878',
          apiKey: 'key-b',
        );
        final repoA = _MockMovieRepository();
        final repoB = _MockMovieRepository();
        final deletesA = <int>[];
        final deletesB = <int>[];
        _stubQueueDelete(repoA, deletesA);
        _stubQueueDelete(repoB, deletesB);

        var repoACalls = 0;
        final pendingReads = <Completer<QueueItems>>[];
        final pendingStarted = Completer<void>();
        when(
          () => repoA.getQueue(
            page: any(named: 'page'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) {
          repoACalls++;
          if (repoACalls == 1) {
            return Future.value(
              _queueItems(55, downloadId: 'hash-a', movieId: 11),
            );
          }
          final completer = Completer<QueueItems>();
          pendingReads.add(completer);
          if (!pendingStarted.isCompleted) pendingStarted.complete();
          return completer.future;
        });

        final container = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(
              () => _EditableInstancesNotifier([radarrA]),
            ),
            movieRepositoryForInstanceProvider(
              radarrA,
            ).overrideWithValue(repoA),
            movieRepositoryForInstanceProvider(
              radarrB,
            ).overrideWithValue(repoB),
          ],
        );
        final instancesNotifier =
            container.read(instancesProvider.notifier)
                as _EditableInstancesNotifier;
        addTearDown(container.dispose);
        final server = AgentServer(
          container: container,
          routerResolver: () => null,
          enableSemantics: false,
        );
        addTearDown(server.stop);

        final step1 = await server.actionExecutor.execute(
          'queue.remove',
          removeParams,
        );
        final step2Future = server.actionExecutor.execute('queue.remove', {
          'confirmToken': step1['confirmToken'],
        });
        await pendingStarted.future.timeout(const Duration(seconds: 5));
        instancesNotifier.replaceForTest([radarrB]);
        final expectation = expectLater(step2Future, throwsA(_isMismatch()));
        for (final pending in pendingReads) {
          if (!pending.isCompleted) {
            pending.complete(
              _queueItems(55, downloadId: 'hash-a', movieId: 11),
            );
          }
        }
        await expectation;

        expect(deletesA, isEmpty);
        expect(deletesB, isEmpty);
        expect(server.confirmStore.pendingCount, 0);
      },
    );
  });
}
