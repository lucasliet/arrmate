import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:arrmate/core/services/log_access_server.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/movie_repository.dart';
import 'package:arrmate/presentation/providers/advanced_providers.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/log_access_provider.dart';
import 'package:arrmate/presentation/providers/network_status_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/fake_log_access_server.dart';

class _MockMovieRepository extends Mock implements MovieRepository {}

void main() {
  final radarr = Instance(
    id: 'radarr-id',
    label: 'Movies',
    url: 'http://nas:7878',
    apiKey: 'configured-key',
    headers: [InstanceHeader(name: 'X-Proxy', value: 'proxy-secret')],
  );
  late FakeLogAccessServer server;
  late StreamController<NetworkAvailability> network;
  late List<bool> wakelock;
  late _MockMovieRepository movies;

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [
        logAccessServerFactoryProvider.overrideWithValue((reader) {
          server.reader = reader;
          return server;
        }),
        logAccessWakelockProvider.overrideWithValue(
          ({required bool enable}) async => wakelock.add(enable),
        ),
        networkAvailabilityProvider.overrideWith((ref) => network.stream),
        arrLogInstancesProvider.overrideWithValue([radarr]),
        instancesProvider.overrideWith(() => _Instances([radarr])),
        movieRepositoryForInstanceProvider(radarr).overrideWithValue(movies),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    server = FakeLogAccessServer();
    network = StreamController();
    wakelock = [];
    movies = _MockMovieRepository();
  });

  testWidgets('should open for a limited time and close by itself', (
    tester,
  ) async {
    final container = createContainer();
    await container.read(logAccessProvider.notifier).open();

    expect(container.read(logAccessProvider).isOpen, isTrue);
    expect(server.token, hasLength(64));
    expect(wakelock, [true]);

    await tester.pump(logAccessDuration);

    expect(container.read(logAccessProvider).isOpen, isFalse);
    expect(container.read(logAccessProvider).notice, LogAccessNotice.expired);
    expect(server.endpoint, isNull);
    expect(wakelock, [true, false]);
  });

  testWidgets('should use a new token each time', (tester) async {
    final container = createContainer();
    final notifier = container.read(logAccessProvider.notifier);
    await notifier.open();
    final firstToken = server.token;
    await notifier.close();
    await notifier.open();

    expect(server.token, isNot(firstToken));

    await notifier.close();

    expect(container.read(logAccessProvider), const LogAccessState.closed());
  });

  testWidgets('should hand over a ready client configuration', (tester) async {
    final container = createContainer();
    await container.read(logAccessProvider.notifier).open();
    final state = container.read(logAccessProvider);

    expect(jsonDecode(state.clientConfiguration), {
      'mcpServers': {
        'arrmate-logs': {
          'type': 'http',
          'url': '${FakeLogAccessServer.address}',
          'headers': {'Authorization': 'Bearer ${server.token}'},
        },
      },
    });
    expect('$state', isNot(contains(server.token!)));
    await container.read(logAccessProvider.notifier).close();
  });

  testWidgets('should explain why it could not open', (tester) async {
    final container = createContainer();
    server.openFailure = const NoLocalNetworkException();
    await container.read(logAccessProvider.notifier).open();
    final withoutNetwork = container.read(logAccessProvider).notice;

    server.openFailure = Exception('port in use');
    await container.read(logAccessProvider.notifier).open();

    expect(withoutNetwork, LogAccessNotice.noLocalNetwork);
    expect(container.read(logAccessProvider).notice, LogAccessNotice.failed);
    expect(wakelock, isEmpty);
  });

  testWidgets('should close when the device leaves the network', (
    tester,
  ) async {
    final container = createContainer();
    await container.read(logAccessProvider.notifier).open();
    server.isOnNetwork = false;

    network.add(
      NetworkAvailability(interfaces: const [], observedAt: DateTime(2026)),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(
      container.read(logAccessProvider).notice,
      LogAccessNotice.networkChanged,
    );
  });

  testWidgets('should recover the server when the app resumes', (tester) async {
    final container = createContainer();
    await container.read(logAccessProvider.notifier).open();

    _suspendAndResume(tester);
    await tester.pump();

    expect(server.restoreCount, 1);
    expect(container.read(logAccessProvider).isOpen, isTrue);

    server.restoreFailure = Exception('port in use');
    _suspendAndResume(tester);
    await tester.pump();

    expect(container.read(logAccessProvider).notice, LogAccessNotice.failed);
  });

  testWidgets('should serve the app and the servers with secrets masked', (
    tester,
  ) async {
    when(
      () => movies.getLogs(
        page: any(named: 'page'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => LogPage(
        page: 1,
        pageSize: 50,
        totalRecords: 1,
        records: [
          LogEntry(
            time: DateTime.utc(2026),
            level: 'info',
            logger: 'Http',
            message: 'sent configured-key and proxy-secret',
          ),
        ],
      ),
    );
    logger.info('[Test] app entry');
    final container = createContainer();
    await container.read(logAccessProvider.notifier).open();
    final reader = server.reader!;

    expect(
      reader.describeSources(),
      'app: Arrmate (app)\nradarr-id: Movies (Radarr)',
    );
    expect(
      await reader.read('app', page: 1, pageSize: 50),
      contains('app entry'),
    );
    expect(
      await reader.read('radarr-id', page: 1, pageSize: 50),
      contains('sent ***MASKED*** and ***MASKED***'),
    );
    await container.read(logAccessProvider.notifier).close();
  });
}

void _suspendAndResume(WidgetTester tester) {
  const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);
}

class _Instances extends InstancesNotifier {
  _Instances(this._instances);

  final List<Instance> _instances;

  @override
  InstancesState build() => InstancesState(instances: _instances);
}
