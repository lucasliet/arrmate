import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/services/logger_service.dart';
import '../presentation/router/app_router.dart';
import 'agent_action_catalog.dart';
import 'agent_actions.dart';
import 'agent_confirm_store.dart';
import 'agent_connection_file.dart';
import 'agent_constants.dart';
import 'agent_error.dart';
import 'agent_provider_cache.dart';
import 'agent_qbittorrent_auth_lock.dart';
import 'agent_redaction.dart';
import 'agent_state_reader.dart';

/// Compares [a] and [b] in constant time over their UTF-8 bytes so timing
/// side channels cannot reveal the bearer token byte-by-byte.
bool constantTimeEquals(String a, String b) {
  final left = utf8.encode(a);
  final right = utf8.encode(b);
  final maxLen = left.length > right.length ? left.length : right.length;
  var diff = left.length ^ right.length;
  for (var i = 0; i < maxLen; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    diff |= l ^ r;
  }
  return diff == 0;
}

/// Validates that [hostHeader] strictly matches `127.0.0.1:<port>` or
/// `localhost:<port>` to defend against DNS rebinding.
bool isValidAgentHostHeader(String? hostHeader, int port) {
  if (hostHeader == null) return false;
  final normalized = hostHeader.trim().toLowerCase();
  return normalized == '127.0.0.1:$port' || normalized == 'localhost:$port';
}

/// Generates a 32-byte cryptographically random bearer token encoded as
/// 64 lowercase hexadecimal characters.
String generateEphemeralAgentToken([Random? random]) {
  final rng = random ?? Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < 32; i++) {
    buffer.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Local development-only HTTP + JSON server exposing application state and
/// typed actions for automated agents.
///
/// The ephemeral bearer token is kept strictly in memory (and in the
/// `0600`-protected connection file when configured) and is NEVER logged via
/// `LoggerService`.
class AgentServer {
  final ProviderContainer container;
  final GoRouter? Function() _routerResolver;
  final SemanticsNode? Function()? _rootSemanticsResolver;
  final List<AppLogEntry> Function()? _logsReader;
  final int maxBodyBytes;
  final bool enableSemantics;
  final bool Function(HttpRequest request)? _isLoopbackCheck;
  final Duration frameTimeout;
  final Future<void> Function()? _frameWaiter;
  final Future<void> Function(Duration duration)? _settleDelay;

  late final AgentProviderCache providerCache;
  late final AgentQBittorrentAuthLock qbitAuthLock;
  late final AgentConfirmStore confirmStore;
  late final AgentStateReader stateReader;
  late final AgentActionExecutor actionExecutor;

  HttpServer? _server;
  AgentConnectionFile? _connectionFile;
  SemanticsHandle? _semanticsHandle;
  String? _token;
  int _stateVersion = 1;
  int _inFlightRequests = 0;
  bool _firstFrameRendered;
  VoidCallback? _routerListener;
  GoRouter? _listenedRouter;

  AgentServer({
    required this.container,
    GoRouter? Function()? routerResolver,
    SemanticsNode? Function()? rootSemanticsResolver,
    List<AppLogEntry> Function()? logsReader,
    AgentConfirmStore? confirmStore,
    AgentQBittorrentAuthLock? qbitAuthLock,
    AgentProviderCache? providerCache,
    this.maxBodyBytes = agentMaxBodyBytes,
    this.enableSemantics = true,
    bool Function(HttpRequest request)? isLoopbackCheck,
    this.frameTimeout = agentFrameTimeout,
    Future<void> Function()? frameWaiter,
    Future<void> Function(Duration duration)? settleDelay,
    bool initialFirstFrameRendered = false,
  }) : _routerResolver = routerResolver ?? (() => maybeAppRouter),
       _rootSemanticsResolver = rootSemanticsResolver,
       _logsReader = logsReader,
       _isLoopbackCheck = isLoopbackCheck,
       _frameWaiter = frameWaiter,
       _settleDelay = settleDelay,
       _firstFrameRendered = initialFirstFrameRendered {
    this.providerCache = providerCache ?? AgentProviderCache(container);
    this.qbitAuthLock = qbitAuthLock ?? AgentQBittorrentAuthLock();
    this.confirmStore = confirmStore ?? AgentConfirmStore();
    stateReader = AgentStateReader(
      container: container,
      routerResolver: _routerResolver,
      rootSemanticsResolver: _rootSemanticsResolver,
      isFirstFrameRendered: () => _firstFrameRendered,
      inFlightRequestsCount: () => _inFlightRequests,
      stateVersionReader: () => _stateVersion,
      logsReader: _logsReader,
    );
    actionExecutor = AgentActionExecutor(
      container: container,
      stateReader: stateReader,
      providerCache: this.providerCache,
      qbitAuthLock: this.qbitAuthLock,
      confirmStore: this.confirmStore,
      routerResolver: _routerResolver,
      frameWaiter: _frameWaiter,
      settleDelay: _settleDelay,
      frameTimeout: frameTimeout,
      onStateMutated: bumpStateVersion,
    );
  }

  /// Bound TCP port once [start] completes.
  int get port {
    final server = _server;
    if (server == null) {
      throw StateError('AgentServer is not running.');
    }
    return server.port;
  }

  /// Ephemeral bearer token for this running instance.
  String get token {
    final value = _token;
    if (value == null) {
      throw StateError('AgentServer is not running.');
    }
    return value;
  }

  /// Whether the HTTP server is currently bound and serving requests.
  bool get isRunning => _server != null;

  /// Current monotonic state version.
  int get stateVersion => _stateVersion;

  /// Increments the monotonic state version.
  void bumpStateVersion() {
    _stateVersion++;
  }

  /// Marks that the first frame has rendered (automatically wired when a
  /// Flutter [WidgetsBinding] is present).
  void markFirstFrameRendered() {
    if (!_firstFrameRendered) {
      _firstFrameRendered = true;
      bumpStateVersion();
    }
  }

  /// Starts the HTTP server on `127.0.0.1:0`.
  ///
  /// When [connectionInfoPath] is provided, writes `{port, token}` securely
  /// via [AgentConnectionFile].
  Future<void> start({String? connectionInfoPath}) async {
    if (_server != null) return;

    final token = generateEphemeralAgentToken();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _token = token;

    if (enableSemantics) {
      try {
        _semanticsHandle = WidgetsBinding.instance.ensureSemantics();
      } catch (_) {
        // Pure Dart tests may run without a WidgetsBinding.
      }
    }

    if (!_firstFrameRendered) {
      try {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          markFirstFrameRendered();
        });
      } catch (_) {
        // Pure Dart tests may run without a WidgetsBinding.
      }
    }

    _attachRouterListener();

    unawaited(server.forEach(_handleRequest));

    if (connectionInfoPath != null) {
      final connectionFile = AgentConnectionFile(connectionInfoPath);
      try {
        await connectionFile.write(port: server.port, token: token);
        _connectionFile = connectionFile;
      } catch (_) {
        await stop();
        rethrow;
      }
    }
  }

  /// Stops the server, invalidates confirmation tokens, disposes cached
  /// provider subscriptions and semantics handle, and removes the connection
  /// info file.
  Future<void> stop() async {
    _detachRouterListener();
    confirmStore.invalidateAll();
    providerCache.dispose();
    _semanticsHandle?.dispose();
    _semanticsHandle = null;

    final file = _connectionFile;
    _connectionFile = null;
    if (file != null) {
      await file.delete();
    }

    final server = _server;
    _server = null;
    _token = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  void _attachRouterListener() {
    final router = _routerResolver();
    if (router == null) return;
    _routerListener = bumpStateVersion;
    _listenedRouter = router;
    router.routerDelegate.addListener(_routerListener!);
  }

  void _detachRouterListener() {
    final router = _listenedRouter;
    final listener = _routerListener;
    if (router != null && listener != null) {
      router.routerDelegate.removeListener(listener);
    }
    _listenedRouter = null;
    _routerListener = null;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      _applyCommonHeaders(request.response);

      // 1. Loopback remote address check.
      final isLoopback =
          _isLoopbackCheck?.call(request) ??
          (request.connectionInfo?.remoteAddress.isLoopback ?? false);
      if (!isLoopback) {
        await _sendError(
          request.response,
          const AgentError(
            statusCode: 403,
            code: AgentErrorCode.forbidden,
            message: 'Non-loopback client address rejected.',
          ),
        );
        return;
      }

      // 2. Reject any request carrying an Origin header (browser CSRF/DNS
      //    rebinding defense).
      if (request.headers['origin'] != null) {
        await _sendError(
          request.response,
          const AgentError(
            statusCode: 403,
            code: AgentErrorCode.forbiddenOrigin,
            message: 'Requests with an Origin header are rejected.',
          ),
        );
        return;
      }

      // 3. Strict Host header check matching 127.0.0.1:<port> or
      //    localhost:<port>.
      final hostHeaders = request.headers[HttpHeaders.hostHeader];
      final hostHeader = hostHeaders != null && hostHeaders.length == 1
          ? hostHeaders.first
          : null;
      if (!isValidAgentHostHeader(hostHeader, port)) {
        await _sendError(
          request.response,
          const AgentError(
            statusCode: 403,
            code: AgentErrorCode.forbiddenHost,
            message: 'Invalid Host header.',
          ),
        );
        return;
      }

      // 4. Bearer authentication BEFORE routing (never accepted in query).
      if (!_isAuthorized(request)) {
        await _sendError(request.response, AgentError.unauthorized());
        return;
      }

      // 5. Route authenticated requests.
      await _routeRequest(request);
    } on AgentError catch (error) {
      await _sendError(request.response, error);
    } catch (error) {
      await _sendError(
        request.response,
        AgentError(
          statusCode: 500,
          code: AgentErrorCode.internalError,
          message: redactErrorMessage(error),
        ),
      );
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final expectedToken = _token;
    if (expectedToken == null || expectedToken.isEmpty) return false;
    final authHeaders = request.headers[HttpHeaders.authorizationHeader];
    if (authHeaders == null || authHeaders.length != 1) return false;
    final header = authHeaders.first.trim();
    const prefix = 'Bearer ';
    if (!header.startsWith(prefix)) return false;
    final provided = header.substring(prefix.length);
    if (provided.isEmpty) return false;
    return constantTimeEquals(provided, expectedToken);
  }

  Future<void> _routeRequest(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method.toUpperCase();

    if (path == '/v1/health') {
      if (method != 'GET') {
        throw const AgentError(
          statusCode: 405,
          code: AgentErrorCode.methodNotAllowed,
          message: 'Use GET for /v1/health.',
        );
      }
      await _sendJson(request.response, 200, stateReader.readHealth());
      return;
    }

    if (path == '/v1/state') {
      if (method != 'GET') {
        throw const AgentError(
          statusCode: 405,
          code: AgentErrorCode.methodNotAllowed,
          message: 'Use GET for /v1/state.',
        );
      }
      await _sendJson(request.response, 200, stateReader.readState());
      return;
    }

    if (path == '/v1/actions') {
      if (method != 'GET') {
        throw const AgentError(
          statusCode: 405,
          code: AgentErrorCode.methodNotAllowed,
          message: 'Use GET for /v1/actions.',
        );
      }
      await _sendJson(request.response, 200, {
        'agentVersion': agentSentinel,
        'actions': agentActionCatalog,
      });
      return;
    }

    const actionPrefix = '/v1/actions/';
    if (path.startsWith(actionPrefix)) {
      if (method != 'POST') {
        throw const AgentError(
          statusCode: 405,
          code: AgentErrorCode.methodNotAllowed,
          message: 'Use POST for /v1/actions/{name}.',
        );
      }
      final actionName = Uri.decodeComponent(
        path.substring(actionPrefix.length),
      );
      if (actionName.isEmpty || actionName.contains('/')) {
        throw AgentError.notFound('Invalid action path.');
      }

      final params = await _readJsonObjectBody(request);
      _inFlightRequests++;
      final Map<String, dynamic> result;
      try {
        result = await actionExecutor.execute(actionName, params);
      } finally {
        // The action itself is no longer in flight; only the request's own
        // post-processing remains. Decrement before checking idle state so the
        // action response (and waitForIdle) can observe inFlightRequests == 0.
        _inFlightRequests--;
      }
      await actionExecutor.waitForFrame();
      await actionExecutor.waitForIdleIfRequested(params);
      final state = stateReader.readState();
      await _sendJson(request.response, 200, {
        'action': actionName,
        'result': result,
        'state': state,
      });
      return;
    }

    throw AgentError.notFound(
      'Unknown endpoint "$path".',
      details: {'path': path},
    );
  }

  Future<Map<String, dynamic>> _readJsonObjectBody(HttpRequest request) async {
    final contentType = request.headers.contentType;
    if (contentType == null ||
        contentType.mimeType.toLowerCase() != 'application/json') {
      throw const AgentError(
        statusCode: 415,
        code: AgentErrorCode.unsupportedMediaType,
        message: 'POST requests require Content-Type: application/json.',
      );
    }

    if (request.contentLength > maxBodyBytes) {
      throw AgentError(
        statusCode: 413,
        code: AgentErrorCode.payloadTooLarge,
        message: 'Request body exceeds the $maxBodyBytes-byte limit.',
      );
    }

    final buffer = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in request) {
      total += chunk.length;
      if (total > maxBodyBytes) {
        throw AgentError(
          statusCode: 413,
          code: AgentErrorCode.payloadTooLarge,
          message: 'Request body exceeds the $maxBodyBytes-byte limit.',
        );
      }
      buffer.add(chunk);
    }

    final rawBytes = buffer.takeBytes();
    if (rawBytes.isEmpty) {
      return const {};
    }

    final String bodyText;
    try {
      bodyText = utf8.decode(rawBytes);
    } on FormatException {
      throw AgentError.invalidParams('Request body must be valid UTF-8 JSON.');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(bodyText);
    } on FormatException {
      throw AgentError.invalidParams('Request body must be valid JSON.');
    }

    if (decoded is! Map) {
      throw AgentError.invalidParams('Request body must be a JSON object.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  void _applyCommonHeaders(HttpResponse response) {
    response.headers.set(agentHeaderName, agentSentinel);
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.contentType = ContentType.json;
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    response.statusCode = statusCode;
    _applyCommonHeaders(response);
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  Future<void> _sendError(HttpResponse response, AgentError error) async {
    await _sendJson(response, error.statusCode, error.toJson());
  }
}
