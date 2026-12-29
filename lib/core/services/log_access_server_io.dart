import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart';

import 'log_access_reader.dart';
import 'log_access_server.dart';
import 'logger_service.dart';

/// Lists the network interfaces of the device.
typedef NetworkInterfaceLister = Future<List<NetworkInterface>> Function();

Future<List<NetworkInterface>> _listInterfaces() =>
    NetworkInterface.list(type: InternetAddressType.IPv4);

/// [LogAccessServer] speaking MCP over Streamable HTTP.
///
/// It listens only on the local network address, never on every interface, and
/// refuses requests sent by web pages. The path is a random code that changes in
/// each opening, so only who was given the address can connect, and it is short
/// enough to type by hand.
class PlatformLogAccessServer implements LogAccessServer {
  /// Creates the server; [interfaces] and [clock] exist for tests.
  PlatformLogAccessServer(
    this._reader, {
    NetworkInterfaceLister interfaces = _listInterfaces,
    DateTime Function() clock = DateTime.now,
  }) : _interfaces = interfaces,
       _clock = clock;

  static const _preferredPort = 7007;
  static const _codeLength = 6;
  static const _codeAlphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
  static const _probeTimeout = Duration(seconds: 2);
  static const _defaultPageSize = 50;
  static const _maxPageSize = 200;

  final LogAccessReader _reader;
  final NetworkInterfaceLister _interfaces;
  final DateTime Function() _clock;

  StreamableMcpServer? _server;
  Uri? _endpoint;
  bool _isClosed = true;
  DateTime _expiresAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Uri? get endpoint => _endpoint;

  @override
  Future<Uri> open({required DateTime expiresAt}) async {
    await close();
    _isClosed = false;
    _expiresAt = expiresAt;
    final address = localNetworkAddress(await _interfaces());
    if (address == null) throw const NoLocalNetworkException();
    final path = '/${_createCode()}';
    try {
      return await _listen(address, _preferredPort, path);
    } on SocketException {
      return _listen(address, 0, path);
    }
  }

  @override
  Future<bool> hasNetworkAddress() async {
    final host = _endpoint?.host;
    if (host == null) return false;
    final interfaces = await _interfaces();
    return interfaces
        .expand((interface) => interface.addresses)
        .any((address) => address.address == host);
  }

  @override
  Future<void> restoreIfUnreachable() async {
    final endpoint = _endpoint;
    if (endpoint == null || await _isReachable(endpoint)) return;
    if (_endpoint != endpoint) return;
    await _server?.stop();
    await _listen(endpoint.host, endpoint.port, endpoint.path);
  }

  @override
  Future<void> close() async {
    final server = _server;
    _server = null;
    _endpoint = null;
    _isClosed = true;
    await server?.stop();
  }

  static String _createCode() {
    final random = Random.secure();
    return [
      for (var index = 0; index < _codeLength; index++)
        _codeAlphabet[random.nextInt(_codeAlphabet.length)],
    ].join();
  }

  Future<Uri> _listen(String host, int port, String path) async {
    silenceMcpLogs();
    final server = StreamableMcpServer(
      serverFactory: (_) => _createMcpServer(),
      host: host,
      port: port,
      path: path,
      enableJsonResponse: true,
      allowedHosts: {host},
      allowedOrigins: {'http://$host'},
      authenticator: (_) => _clock().isBefore(_expiresAt),
    );
    await server.start();
    if (_isClosed) {
      await server.stop();
      throw StateError('Log access closed while opening');
    }
    _server = server;
    return _endpoint = Uri(
      scheme: 'http',
      host: host,
      port: server.boundPort,
      path: path,
    );
  }

  Future<bool> _isReachable(Uri endpoint) async {
    try {
      final socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        timeout: _probeTimeout,
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  McpServer _createMcpServer() {
    final server = McpServer(
      const Implementation(name: 'arrmate-logs', version: '1.0.0'),
      options: const McpServerOptions(
        instructions:
            'Read-only access to the logs of the Arrmate app and of its Radarr '
            'and Sonarr servers. Server addresses and secrets are masked in '
            'the results, so searching for them finds nothing. Times are UTC.',
      ),
    );
    _registerSourcesTool(server);
    _registerReadTool(server);
    _registerSearchTool(server);
    return server;
  }

  void _registerSourcesTool(McpServer server) {
    server.registerTool(
      'list_log_sources',
      description: 'Lists the logs that can be read, with their source ids.',
      annotations: _readOnly,
      callback: (args, extra) => _answer(() async => _reader.describeSources()),
    );
  }

  void _registerReadTool(McpServer server) {
    server.registerTool(
      'read_logs',
      description: 'Reads one log page by page, newest entries first.',
      annotations: _readOnly,
      inputSchema: JsonSchema.object(
        properties: {
          'source': JsonSchema.string(
            description: 'Source id returned by list_log_sources.',
          ),
          'page': JsonSchema.integer(minimum: 1, defaultValue: 1),
          'page_size': JsonSchema.integer(
            minimum: 1,
            maximum: _maxPageSize,
            defaultValue: _defaultPageSize,
          ),
        },
        required: ['source'],
      ),
      callback: (args, extra) => _answer(
        () => _reader.read(
          args['source'] as String,
          page: args['page'] as int? ?? 1,
          pageSize: args['page_size'] as int? ?? _defaultPageSize,
        ),
      ),
    );
  }

  void _registerSearchTool(McpServer server) {
    server.registerTool(
      'search_logs',
      description:
          'Searches the logs for a text, a minimum severity or a period, '
          'newest entries first. Omit source to search every log.',
      annotations: _readOnly,
      inputSchema: JsonSchema.object(
        properties: {
          'query': JsonSchema.string(
            description:
                'Case-insensitive text found in the message, the logger or '
                'the exception.',
          ),
          'source': JsonSchema.string(
            description: 'Source id returned by list_log_sources.',
          ),
          'level': JsonSchema.string(
            enumValues: LogAccessReader.levels,
            description: 'Lowest severity to return.',
          ),
          'since': JsonSchema.string(
            description:
                'Oldest time to return, in ISO 8601, for example '
                '2026-01-31T18:00:00Z.',
          ),
          'limit': JsonSchema.integer(
            minimum: 1,
            maximum: _maxPageSize,
            defaultValue: _defaultPageSize,
          ),
        },
      ),
      callback: (args, extra) =>
          _answer(() => _reader.search(_parseSearch(args))),
    );
  }

  static const _readOnly = ToolAnnotations(
    readOnlyHint: true,
    destructiveHint: false,
    openWorldHint: false,
  );

  static LogSearch _parseSearch(Map<String, dynamic> args) {
    final since = args['since'] as String?;
    final sinceTime = since == null ? null : DateTime.tryParse(since);
    if (since != null && sinceTime == null) {
      throw LogAccessException('Invalid since "$since": use ISO 8601.');
    }
    return LogSearch(
      query: args['query'] as String? ?? '',
      sourceId: args['source'] as String?,
      minimumLevel: args['level'] as String?,
      since: sinceTime,
      limit: args['limit'] as int? ?? _defaultPageSize,
    );
  }

  static Future<CallToolResult> _answer(Future<String> Function() read) async {
    try {
      return CallToolResult(content: [TextContent(text: await read())]);
    } on LogAccessException catch (error) {
      return CallToolResult(
        isError: true,
        content: [TextContent(text: error.message)],
      );
    } catch (error, stackTrace) {
      logger.error('[LogAccess] Could not answer', error, stackTrace);
      return const CallToolResult(
        isError: true,
        content: [TextContent(text: 'The logs could not be read.')],
      );
    }
  }
}

/// Returns the address of [interfaces] that other devices on the local network
/// can reach, or `null` when there is none.
///
/// Mobile data and VPN interfaces are never used, so the logs stay on the
/// local network. Wi-Fi and Ethernet win over any other interface, such as the
/// one of a personal hotspot.
@visibleForTesting
String? localNetworkAddress(List<NetworkInterface> interfaces) {
  final candidates = interfaces
      .where((interface) => !_remoteInterface.hasMatch(interface.name))
      .toList();
  final preferred = candidates.where(
    (interface) => _physicalInterface.hasMatch(interface.name),
  );
  return [...preferred, ...candidates]
      .expand((interface) => interface.addresses)
      .where((address) => !address.isLoopback && !address.isLinkLocal)
      .where((address) => _isPrivate(address.rawAddress))
      .map((address) => address.address)
      .firstOrNull;
}

final _remoteInterface = RegExp(
  r'^(rmnet|ccmni|pdp_ip|wwan|v4-rmnet|clat|tun|utun|tap|ppp|ipsec|wg|'
  r'tailscale|zt|docker|br-|veth|virbr|vmnet|vboxnet|vethernet)',
  caseSensitive: false,
);

final _physicalInterface = RegExp(
  r'^(wlan|wl|wi-?fi|en|eth)',
  caseSensitive: false,
);

bool _isPrivate(List<int> address) => switch (address) {
  [10, _, _, _] || [192, 168, _, _] => true,
  [172, final second, _, _] => second >= 16 && second < 32,
  _ => false,
};
