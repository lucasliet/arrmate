import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arrmate/core/services/log_access_reader.dart';
import 'package:arrmate/core/services/log_access_redactor.dart';
import 'package:arrmate/core/services/log_access_server.dart';
import 'package:arrmate/core/services/log_access_server_io.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

void main() {
  const hexKey = '0123456789abcdef0123456789abcdef';
  late DateTime now;
  late List<NetworkInterface> interfaces;
  late PlatformLogAccessServer server;
  Future<void> Function()? onListInterfaces;

  setUp(() {
    now = DateTime(2026);
    onListInterfaces = null;
    interfaces = [
      _FakeInterface('wlan0', [_LoopbackAsLan()]),
    ];
    server = PlatformLogAccessServer(
      LogAccessReader(
        sources: () => [_source],
        redactor: () => LogAccessRedactor(const []),
      ),
      interfaces: () async {
        await onListInterfaces?.call();
        return interfaces;
      },
      clock: () => now,
    );
  });

  tearDown(() => server.close());

  Future<Uri> open() =>
      server.open(expiresAt: now.add(const Duration(minutes: 30)));

  for (final protocol in [McpProtocol.require2026, McpProtocol.legacy]) {
    group('LogAccessServer with a ${protocol.name} client', () {
      late McpClient client;

      setUp(() async {
        client = McpClient(
          const Implementation(name: 'test', version: '1.0.0'),
          options: McpClientOptions(protocol: protocol),
        );
        await client.connect(StreamableHttpClientTransport(await open()));
      });

      tearDown(() => client.close());

      Future<CallToolResult> call(
        String name, [
        Map<String, dynamic> arguments = const {},
      ]) => client.callTool(CallToolRequest(name: name, arguments: arguments));

      test('should offer only read-only tools', () async {
        final tools = (await client.listTools()).tools;

        expect(tools.map((tool) => tool.name), [
          'list_log_sources',
          'read_logs',
          'search_logs',
        ]);
        expect(
          tools.map((tool) => tool.annotations?.readOnlyHint),
          everyElement(isTrue),
        );
      });

      test('should list, read and search the logs with keys masked', () async {
        final read = _text(await call('read_logs', {'source': 'radarr'}));

        expect(_text(await call('list_log_sources')), contains('radarr'));
        expect(read, contains('Import failed'));
        expect(read, isNot(contains(hexKey)));
        expect(
          _text(
            await call('search_logs', {'query': 'IMPORT', 'level': 'warn'}),
          ),
          startsWith('1 matching entries'),
        );
      });

      test('should explain a request the agent can correct', () async {
        final unknown = await call('read_logs', {'source': 'other'});
        final invalid = await call('search_logs', {'since': 'yesterday'});

        expect(unknown.isError, isTrue);
        expect(_text(unknown), contains('Unknown source'));
        expect(invalid.isError, isTrue);
        expect(_text(invalid), contains('ISO 8601'));
      });
    });
  }

  group('LogAccessServer protection', () {
    test('should not send details of an unexpected error', () async {
      final failing = PlatformLogAccessServer(
        LogAccessReader(
          sources: () => throw StateError('internal detail'),
          redactor: () => LogAccessRedactor(const []),
        ),
        interfaces: () async => interfaces,
        clock: () => now,
      );
      addTearDown(failing.close);
      final client = McpClient(
        const Implementation(name: 'test', version: '1.0.0'),
      );
      addTearDown(client.close);
      await client.connect(
        StreamableHttpClientTransport(
          await failing.open(expiresAt: now.add(const Duration(minutes: 1))),
        ),
      );

      final result = await client.callTool(
        const CallToolRequest(name: 'list_log_sources'),
      );

      expect(result.isError, isTrue);
      expect(_text(result), isNot(contains('internal detail')));
    });

    test('should require the code of the address', () async {
      final endpoint = await open();

      expect(endpoint.path, matches(RegExp(r'^/[a-z2-9]{8}$')));
      for (final path in ['', '/', '/mcp', '/aaaaaaaa', '${endpoint.path}/']) {
        expect(
          await _post(endpoint.replace(path: path)),
          HttpStatus.notFound,
          reason: path,
        );
      }
    });

    test('should change only the code in each opening', () async {
      final first = await open();
      await server.close();

      final second = await open();

      expect(second.origin, first.origin);
      expect(second.path, isNot(first.path));
      expect(await _post(first), HttpStatus.notFound);
    });

    test('should use another port when the usual one is taken', () async {
      final usualPort = (await open()).port;
      await server.close();
      final other = await ServerSocket.bind('127.0.0.1', usualPort);
      addTearDown(other.close);

      final endpoint = await open();

      expect(endpoint.port, isNot(usualPort));
      expect(await _post(endpoint), HttpStatus.ok);
    });

    test('should refuse web pages and other host names', () async {
      final endpoint = await open();

      expect(
        await _post(endpoint, headers: {'origin': 'https://evil.example'}),
        HttpStatus.forbidden,
      );
      expect(
        await _post(endpoint, headers: {'origin': endpoint.origin}),
        HttpStatus.forbidden,
      );
      expect(
        await _post(endpoint, headers: {'host': 'evil.example'}),
        HttpStatus.forbidden,
      );
    });

    test('should refuse every request once the time ends', () async {
      final endpoint = await open();

      now = now.add(const Duration(minutes: 30));

      expect(await _post(endpoint), HttpStatus.forbidden);
    });

    test('should refuse connections after closing', () async {
      final endpoint = await open();

      await server.close();

      await expectLater(_post(endpoint), throwsA(isA<SocketException>()));
      expect(server.endpoint, isNull);
    });

    test('should drop a connection left open when closing', () async {
      final endpoint = await open();
      final socket = await Socket.connect(endpoint.host, endpoint.port);
      addTearDown(socket.destroy);

      await server.close();

      await expectLater(socket.drain<void>(), completes);
    });
  });

  group('LogAccessServer network', () {
    test('should not stay open when closed while opening', () async {
      onListInterfaces = server.close;

      await expectLater(open(), throwsStateError);
      expect(server.endpoint, isNull);
    });

    test('should keep a healthy server and its endpoint', () async {
      final endpoint = await open();

      await server.restoreIfUnreachable();

      expect(server.endpoint, endpoint);
      expect(await _post(endpoint), HttpStatus.ok);
    });

    test('should notice the device left the network', () async {
      await open();
      expect(await server.hasNetworkAddress(), isTrue);

      interfaces = [];

      expect(await server.hasNetworkAddress(), isFalse);
    });

    test('should not open without a local network', () async {
      interfaces = [
        _FakeInterface('rmnet0', [InternetAddress('10.20.30.40')]),
      ];

      await expectLater(open(), throwsA(isA<NoLocalNetworkException>()));
    });
  });

  group('localNetworkAddress', () {
    String? pick(Map<String, String> addresses) => localNetworkAddress([
      for (final MapEntry(:key, :value) in addresses.entries)
        _FakeInterface(key, [InternetAddress(value)]),
    ]);

    test('should prefer Wi-Fi over any other local interface', () {
      expect(
        pick({'ap0': '192.168.43.1', 'wlan0': '192.168.0.12'}),
        '192.168.0.12',
      );
    });

    test('should accept a personal hotspot', () {
      expect(pick({'bridge100': '172.20.10.1'}), '172.20.10.1');
    });

    test('should skip mobile data, VPN and public addresses', () {
      expect(
        pick({
          'rmnet_data0': '10.1.2.3',
          'pdp_ip0': '10.1.2.4',
          'tun0': '10.8.0.2',
          'utun3': '10.8.0.3',
          'eth0': '203.0.113.7',
          'lo': '127.0.0.1',
        }),
        isNull,
      );
    });
  });
}

final _source = LogSource(
  id: 'radarr',
  name: 'Movies',
  service: 'Radarr',
  load: ({int page = 1, int pageSize = 50}) async => LogPage(
    page: page,
    pageSize: pageSize,
    totalRecords: 2,
    records: [
      LogEntry(
        time: DateTime.utc(2026),
        level: 'error',
        logger: 'ImportService',
        message: 'Import failed, apikey=0123456789abcdef0123456789abcdef',
      ),
      LogEntry(
        time: DateTime.utc(2025),
        level: 'info',
        logger: 'ImportService',
        message: 'Import finished',
      ),
    ],
  ),
);

String _text(CallToolResult result) =>
    (result.content.single as TextContent).text;

Future<int> _post(
  Uri endpoint, {
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(endpoint);
    request.headers
      ..set('content-type', 'application/json')
      ..set('accept', 'application/json, text/event-stream');
    headers.forEach(request.headers.set);
    request.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {
          'protocolVersion': '2025-11-25',
          'capabilities': <String, dynamic>{},
          'clientInfo': {'name': 'test', 'version': '1.0.0'},
        },
      }),
    );
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

class _FakeInterface implements NetworkInterface {
  _FakeInterface(this.name, this.addresses);

  @override
  final String name;

  @override
  final List<InternetAddress> addresses;

  @override
  int get index => 0;
}

/// Loopback address presented as a local network one, so tests can listen on
/// it whatever the network of the machine is.
class _LoopbackAsLan extends Fake implements InternetAddress {
  @override
  String get address => '127.0.0.1';

  @override
  bool get isLoopback => false;

  @override
  bool get isLinkLocal => false;

  @override
  Uint8List get rawAddress => Uint8List.fromList([192, 168, 0, 2]);
}
