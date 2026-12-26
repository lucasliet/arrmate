import 'dart:convert';
import 'dart:io';

import 'package:arrmate/agent/agent_connection_file.dart';
import 'package:arrmate/agent/agent_constants.dart';
import 'package:arrmate/agent/agent_error.dart';
import 'package:arrmate/agent/agent_server.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/movies/providers/movies_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart' show Level;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyInstancesNotifier extends InstancesNotifier {
  @override
  InstancesState build() => const InstancesState(isLoading: false);
}

Future<({int status, Map<String, String> headers, Map<String, dynamic> body})>
_rawHttp({
  required int port,
  required String method,
  required String path,
  Map<String, String>? headers,
  String? body,
}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    final requestHeaders = <String, String>{
      'Host': '127.0.0.1:$port',
      'Connection': 'close',
      ...?headers,
    };
    final bodyBytes = body != null ? utf8.encode(body) : const <int>[];
    if (body != null) {
      requestHeaders['Content-Length'] = '${bodyBytes.length}';
    }

    final req = StringBuffer('$method $path HTTP/1.1\r\n');
    for (final entry in requestHeaders.entries) {
      req.write('${entry.key}: ${entry.value}\r\n');
    }
    req.write('\r\n');
    socket.add(utf8.encode(req.toString()));
    if (bodyBytes.isNotEmpty) {
      socket.add(bodyBytes);
    }
    await socket.flush();

    final raw = await socket.fold<List<int>>([], (acc, chunk) {
      acc.addAll(chunk);
      return acc;
    });
    final text = utf8.decode(raw);
    final splitIndex = text.indexOf('\r\n\r\n');
    final head = text.substring(0, splitIndex);
    final payload = text.substring(splitIndex + 4);
    final lines = head.split('\r\n');
    final status = int.parse(lines.first.split(' ')[1]);
    final parsedHeaders = <String, String>{};
    for (final line in lines.skip(1)) {
      final idx = line.indexOf(':');
      if (idx > 0) {
        parsedHeaders[line.substring(0, idx).trim().toLowerCase()] = line
            .substring(idx + 1)
            .trim();
      }
    }
    return (
      status: status,
      headers: parsedHeaders,
      body: jsonDecode(payload) as Map<String, dynamic>,
    );
  } finally {
    await socket.close();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AgentServer HTTP security & protocol', () {
    late ProviderContainer container;
    late AgentServer server;

    setUp(() async {
      container = ProviderContainer();
      server = AgentServer(
        container: container,
        routerResolver: () => null,
        enableSemantics: false,
        maxBodyBytes: 256,
        logsReader: () => [
          AppLogEntry(
            time: DateTime.utc(2026, 12, 24, 1, 0),
            level: Level.error,
            message:
                'Failed request to http://user:pass@radarr.local:7878/api?apikey=secret123',
            error: 'Authorization: Bearer topsecretvalue',
          ),
        ],
      );
      await server.start();
    });

    tearDown(() async {
      await server.stop();
      container.dispose();
    });

    test(
      'returns 401 before routing when Authorization header is missing, wrong, or passed via query',
      () async {
        // Unknown route still returns 401 (never 404) when unauthenticated.
        final missing = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/nonexistent-endpoint',
        );
        expect(missing.status, 401);
        expect(missing.headers[agentHeaderName.toLowerCase()], agentSentinel);
        expect(missing.body['code'], AgentErrorCode.unauthorized);

        // Query token must NEVER be accepted.
        final inQuery = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health?token=${server.token}',
        );
        expect(inQuery.status, 401);
        expect(inQuery.body['code'], AgentErrorCode.unauthorized);

        // Wrong Bearer token rejected.
        final wrongToken = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {'Authorization': 'Bearer ${'0' * 64}'},
        );
        expect(wrongToken.status, 401);
        expect(wrongToken.body['code'], AgentErrorCode.unauthorized);

        // Ephemeral token must never be logged in LoggerService.
        for (final entry in logger.logs) {
          expect(entry.message, isNot(contains(server.token)));
          expect('${entry.error}', isNot(contains(server.token)));
        }
      },
    );

    test(
      'validates Host strictly against 127.0.0.1:<port> and localhost:<port>',
      () async {
        final okIp = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {
            'Host': '127.0.0.1:${server.port}',
            'Authorization': 'Bearer ${server.token}',
          },
        );
        expect(okIp.status, 200);
        expect(okIp.headers[agentHeaderName.toLowerCase()], agentSentinel);

        final okLocalhost = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {
            'Host': 'localhost:${server.port}',
            'Authorization': 'Bearer ${server.token}',
          },
        );
        expect(okLocalhost.status, 200);

        final rebindHost = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {
            'Host': 'attacker.example:${server.port}',
            'Authorization': 'Bearer ${server.token}',
          },
        );
        expect(rebindHost.status, 403);
        expect(rebindHost.body['code'], AgentErrorCode.forbiddenHost);

        final wrongPortHost = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {
            'Host': '127.0.0.1:9999',
            'Authorization': 'Bearer ${server.token}',
          },
        );
        expect(wrongPortHost.status, 403);
        expect(wrongPortHost.body['code'], AgentErrorCode.forbiddenHost);
      },
    );

    test('rejects any request carrying an Origin header', () async {
      final withOrigin = await _rawHttp(
        port: server.port,
        method: 'GET',
        path: '/v1/health',
        headers: {
          'Origin': 'http://localhost:3000',
          'Authorization': 'Bearer ${server.token}',
        },
      );
      expect(withOrigin.status, 403);
      expect(withOrigin.body['code'], AgentErrorCode.forbiddenOrigin);

      final emptyOrigin = await _rawHttp(
        port: server.port,
        method: 'GET',
        path: '/v1/health',
        headers: {'Origin': '', 'Authorization': 'Bearer ${server.token}'},
      );
      expect(emptyOrigin.status, 403);
      expect(emptyOrigin.body['code'], AgentErrorCode.forbiddenOrigin);
    });

    test('rejects non-loopback remote addresses', () async {
      final nonLoopbackServer = AgentServer(
        container: container,
        routerResolver: () => null,
        enableSemantics: false,
        isLoopbackCheck: (_) => false,
      );
      await nonLoopbackServer.start();
      addTearDown(nonLoopbackServer.stop);

      final res = await _rawHttp(
        port: nonLoopbackServer.port,
        method: 'GET',
        path: '/v1/health',
        headers: {'Authorization': 'Bearer ${nonLoopbackServer.token}'},
      );
      expect(res.status, 403);
      expect(res.body['code'], AgentErrorCode.forbidden);
    });

    test(
      'enforces Content-Type application/json and body size limit on POST',
      () async {
        final wrongType = await _rawHttp(
          port: server.port,
          method: 'POST',
          path: '/v1/actions/movies.list',
          headers: {
            'Authorization': 'Bearer ${server.token}',
            'Content-Type': 'text/plain',
          },
          body: '{}',
        );
        expect(wrongType.status, 415);
        expect(wrongType.body['code'], AgentErrorCode.unsupportedMediaType);

        final tooLarge = await _rawHttp(
          port: server.port,
          method: 'POST',
          path: '/v1/actions/movies.list',
          headers: {
            'Authorization': 'Bearer ${server.token}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'search': 'a' * 300}),
        );
        expect(tooLarge.status, 413);
        expect(tooLarge.body['code'], AgentErrorCode.payloadTooLarge);

        final badJson = await _rawHttp(
          port: server.port,
          method: 'POST',
          path: '/v1/actions/movies.list',
          headers: {
            'Authorization': 'Bearer ${server.token}',
            'Content-Type': 'application/json',
          },
          body: '{invalid',
        );
        expect(badJson.status, 400);
        expect(badJson.body['code'], AgentErrorCode.invalidParams);
      },
    );

    test(
      'exposes /v1/health, /v1/actions catalog, and redacted recentErrors in /v1/state',
      () async {
        final healthBefore = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {'Authorization': 'Bearer ${server.token}'},
        );
        expect(healthBefore.status, 200);
        expect(healthBefore.body['ok'], isTrue);
        expect(healthBefore.body['firstFrameRendered'], isFalse);
        expect(healthBefore.body['ready'], isFalse);

        server.markFirstFrameRendered();
        final healthAfter = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/health',
          headers: {'Authorization': 'Bearer ${server.token}'},
        );
        expect(healthAfter.body['firstFrameRendered'], isTrue);
        expect(healthAfter.body['stateVersion'], greaterThan(1));

        final actions = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/actions',
          headers: {'Authorization': 'Bearer ${server.token}'},
        );
        expect(actions.status, 200);
        final actionList = actions.body['actions'] as List;
        expect(actionList, isNotEmpty);
        expect(
          actionList.any(
            (a) =>
                (a as Map)['name'] == 'torrents.delete' &&
                a['inputSchema'] is Map,
          ),
          isTrue,
        );

        final state = await _rawHttp(
          port: server.port,
          method: 'GET',
          path: '/v1/state',
          headers: {'Authorization': 'Bearer ${server.token}'},
        );
        expect(state.status, 200);
        expect(state.body['inFlightRequests'], 0);
        expect(state.body['stateVersion'], isA<int>());
        final recentErrors = state.body['recentErrors'] as List;
        expect(recentErrors, hasLength(1));
        final serialized = jsonEncode(recentErrors);
        expect(serialized, isNot(contains('secret123')));
        expect(serialized, isNot(contains('topsecretvalue')));
        expect(serialized, isNot(contains('user:pass')));
      },
    );

    testWidgets(
      'navigate.tab with waitForIdle returns immediately with inFlightRequests 0 and isLoading false',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/series',
          routes: [
            GoRoute(
              path: '/movies',
              builder: (_, _) => const SizedBox.shrink(),
            ),
            GoRoute(
              path: '/series',
              builder: (_, _) => const SizedBox.shrink(),
            ),
          ],
        );
        addTearDown(router.dispose);

        final actionContainer = ProviderContainer(
          overrides: [
            instancesProvider.overrideWith(_EmptyInstancesNotifier.new),
          ],
        );
        addTearDown(actionContainer.dispose);
        // Pre-warm the movies provider so the route itself is idle.
        await actionContainer.read(moviesProvider.future);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: actionContainer,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump();

        final actionServer = AgentServer(
          container: actionContainer,
          routerResolver: () => router,
          enableSemantics: false,
          initialFirstFrameRendered: true,
          frameWaiter: () async {},
        );
        addTearDown(actionServer.stop);

        final response = await tester.runAsync(() async {
          await actionServer.start();
          final stopwatch = Stopwatch()..start();
          final result = await _rawHttp(
            port: actionServer.port,
            method: 'POST',
            path: '/v1/actions/navigate.tab',
            headers: {
              'Authorization': 'Bearer ${actionServer.token}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'tab': 'movies', 'waitForIdle': true}),
          );
          stopwatch.stop();
          return (result: result, elapsed: stopwatch.elapsed);
        });
        expect(response, isNotNull);
        final result = response!.result;
        expect(result.status, 200);
        expect(result.body['action'], 'navigate.tab');
        final actionResult = result.body['result'] as Map<String, dynamic>;
        expect(actionResult['tab'], 'movies');
        final state = result.body['state'] as Map<String, dynamic>;
        expect(state['route'], '/movies');
        expect(state['tab'], 'movies');
        expect(state['inFlightRequests'], 0);
        expect(state['isLoading'], isFalse);
        expect(response.elapsed, lessThan(const Duration(seconds: 1)));
      },
    );

    test(
      'constantTimeEquals matches exact strings and rejects differing lengths/bytes',
      () {
        expect(constantTimeEquals('abc123', 'abc123'), isTrue);
        expect(constantTimeEquals('abc123', 'abc124'), isFalse);
        expect(constantTimeEquals('abc123', 'abc12'), isFalse);
        expect(constantTimeEquals('', ''), isTrue);
      },
    );
  });

  group('AgentConnectionFile security', () {
    test(
      'creates parent 0700 and file 0600 before writing, refuses existing & symlinks, deletes on stop',
      () async {
        final root = Directory.systemTemp.createTempSync('arrmate-conn-test-');
        addTearDown(() {
          if (root.existsSync()) root.deleteSync(recursive: true);
        });

        final nestedDir = p.join(root.path, 'private_dir');
        final infoPath = p.join(nestedDir, 'agent_info.json');
        final chmodCalls = <(String, String)>[];
        var targetExistedDuringChmod = false;

        final connFile = AgentConnectionFile(
          infoPath,
          isPosix: true,
          chmod: (mode, target) async {
            chmodCalls.add((mode, target));
            if (mode == '600') {
              targetExistedDuringChmod = File(infoPath).existsSync();
            }
            final res = await Process.run('chmod', [mode, target]);
            return res.exitCode;
          },
        );

        await connFile.write(port: 43210, token: 'a' * 64);
        expect(File(infoPath).existsSync(), isTrue);
        // Parent 0700, private staging directory 0700, staged file 0600.
        expect(chmodCalls.map((c) => c.$1).toList(), ['700', '700', '600']);
        expect(chmodCalls[0].$2, nestedDir);
        final stagingDir = chmodCalls[1].$2;
        expect(p.dirname(stagingDir), nestedDir);
        expect(stagingDir, isNot(infoPath));
        expect(p.dirname(chmodCalls[2].$2), stagingDir);
        expect(chmodCalls[2].$2, isNot(infoPath));
        // The target path is only published after chmod 600, so it never
        // exists with the process umask or without the token ready.
        expect(targetExistedDuringChmod, isFalse);

        final dirMode = Directory(nestedDir).statSync().mode & 0x1FF;
        final fileMode = File(infoPath).statSync().mode & 0x1FF;
        expect(dirMode, 0x1C0); // 0700
        expect(fileMode, 0x180); // 0600
        // Staging directory is removed after publication.
        expect(
          Directory(
            nestedDir,
          ).listSync().map((e) => p.basename(e.path)).toList(),
          ['agent_info.json'],
        );

        final parsed =
            jsonDecode(File(infoPath).readAsStringSync())
                as Map<String, dynamic>;
        expect(parsed['port'], 43210);
        expect(parsed['token'], 'a' * 64);

        // Refuses existing file.
        await expectLater(
          () => AgentConnectionFile(infoPath).write(port: 1, token: 'b' * 64),
          throwsA(isA<AgentConnectionFileException>()),
        );

        // Deletes cleanly.
        await connFile.delete();
        expect(File(infoPath).existsSync(), isFalse);

        // Refuses symlink (including dangling symlink).
        final symlinkPath = p.join(nestedDir, 'link_info.json');
        Link(symlinkPath).createSync(p.join(nestedDir, 'does_not_exist.json'));
        await expectLater(
          () =>
              AgentConnectionFile(symlinkPath).write(port: 1, token: 'c' * 64),
          throwsA(isA<AgentConnectionFileException>()),
        );

        // Fail-closed when chmod 600 fails: removes empty file without writing token.
        final failPath = p.join(nestedDir, 'fail_chmod.json');
        final failing = AgentConnectionFile(
          failPath,
          isPosix: true,
          chmod: (mode, _) async => mode == '600' ? 1 : 0,
        );
        await expectLater(
          () => failing.write(port: 1234, token: 'd' * 64),
          throwsA(isA<AgentConnectionFileException>()),
        );
        expect(File(failPath).existsSync(), isFalse);
        expect(
          Directory(nestedDir).listSync().where(
            (entry) => p.basename(entry.path).startsWith('.arrmate-agent-'),
          ),
          isEmpty,
        );
      },
    );

    test(
      'publishes 0600 directly into a shared temp root without touching the root mode',
      () async {
        final sharedRoot = Directory('/tmp');
        expect(sharedRoot.existsSync(), isTrue);
        final infoPath = p.join(
          sharedRoot.path,
          'arrmate-agent-shared-${DateTime.now().microsecondsSinceEpoch}.json',
        );
        addTearDown(() {
          final file = File(infoPath);
          if (file.existsSync()) file.deleteSync();
        });

        final chmodCalls = <(String, String)>[];
        final connFile = AgentConnectionFile(
          infoPath,
          isPosix: true,
          chmod: (mode, target) async {
            chmodCalls.add((mode, target));
            final result = await Process.run('chmod', [mode, target]);
            return result.exitCode;
          },
        );

        await connFile.write(port: 43211, token: 'e' * 64);
        // The shared root itself is never chmodded; only the staging
        // directory and staged file are restricted.
        expect(chmodCalls.map((c) => c.$1).toList(), ['700', '600']);
        expect(chmodCalls.every((c) => c.$2 != sharedRoot.path), isTrue);

        final fileMode = File(infoPath).statSync().mode & 0x1FF;
        expect(fileMode, 0x180); // 0600
        final parsed =
            jsonDecode(File(infoPath).readAsStringSync())
                as Map<String, dynamic>;
        expect(parsed['port'], 43211);
        expect(parsed['token'], 'e' * 64);

        await connFile.delete();
        expect(File(infoPath).existsSync(), isFalse);
      },
    );
  });
}
