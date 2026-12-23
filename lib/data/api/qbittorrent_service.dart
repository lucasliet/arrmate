import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import '../../core/network/api_error.dart';
import '../../core/network/browser_reachability.dart';
import '../../core/network/request_diagnostics.dart';
import '../../core/network/secure_log_interceptor.dart';
import '../../core/services/logger_service.dart';
import '../../core/utils/sensitive_data_redactor.dart';
import '../../domain/models/models.dart';

/// Service for interacting with qBittorrent API v2.
///
/// Supports three authentication modes, resolved from [Instance.apiKey]:
/// - **Cookie-based**: `username:password` format → form-based login + SID cookie.
/// - **API Key (≥v5.2.0)**: any non-empty value without `:` → `Authorization: Bearer`.
/// - **Custom header only**: empty value → relies solely on [Instance.headers]
///   (e.g. an `Authorization: Basic …` entry added via "Add Basic Auth" in
///   Advanced Settings) for both reverse proxies and direct WebUI access.
///
/// In a browser the cookie of the first mode is out of reach: `Set-Cookie`
/// cannot be read and a `Cookie` header cannot be written. The browser keeps
/// and sends the session itself, which only works when qBittorrent is served
/// from the same site as the app; otherwise the requests after an accepted
/// login fail with [BrowserSessionUnavailableError]. When the answers of a
/// qBittorrent on another origin cannot be read at all (no CORS headers, or
/// headers that do not allow credentials), the call fails with
/// [BrowserCrossOriginBlockedError].
class QBittorrentService {
  final Instance instance;
  final Dio _dio;

  /// Whether the session cookie is kept and sent by a browser instead of by
  /// this service.
  final bool _browserManagedSession;

  /// Cookie for session management. Not persisted in MVP.
  ///
  /// Always `null` when the browser manages the session.
  String? _sessionCookie;

  /// Whether a login was accepted while the browser manages the session.
  bool _hasBrowserSession = false;

  /// Whether a request was already accepted while the browser manages the
  /// session, which proves the browser keeps and sends the cookie.
  ///
  /// A rejection that survives a new login is then about that one request
  /// (an endpoint answering 403, for instance), not about the session.
  bool _browserSessionProven = false;

  /// Address of the page running the app, which decides whether a request is
  /// cross-origin for the browser.
  final Uri _pageUri;

  /// Tells whether the server at a URL answers the browser at all, even with
  /// an answer the app cannot read.
  final Future<bool> Function(String url) _canBrowserReach;

  /// Number of accepted logins, which tells a request whether the session it
  /// was rejected with has been replaced since.
  int _sessionGeneration = 0;

  /// Whether authentication uses API key (Bearer token) instead of cookies.
  bool _isApiKey = false;

  /// Login currently in flight, shared by every request that needs a session.
  ///
  /// Parallel requests wait for the same login instead of each starting one:
  /// qBittorrent bans an IP after a few failed logins in a row.
  Future<void>? _loginInFlight;

  /// Set once the server refused the credentials, the browser did not keep
  /// the session of an accepted login, or the browser could not read the
  /// answers of a qBittorrent on another origin.
  ///
  /// From then on every request fails with this error without logging in, so
  /// something that keeps retrying (a poll, several open screens) cannot pile
  /// up failed logins and get the IP banned. Only [allowAuthenticationRetry]
  /// clears it.
  UnauthorizedError? _refusal;

  /// Lets the next request try to log in again after the credentials were
  /// refused.
  ///
  /// Meant for something the user did on purpose — opening the list, pressing
  /// retry or refresh. Editing the instance creates a new service, which starts
  /// clean.
  void allowAuthenticationRetry() => _refusal = null;

  /// Every candidate base URL that may be tried when the active one fails.
  final List<String> _candidateUrls;

  /// Base URL currently considered active. Promoted to a fallback only after
  /// that fallback answers successfully, so a fallback returning 401/500 never
  /// traps the client on it. Mirrors [ApiClient._activeBaseUrl].
  String _activeUrl;

  /// Set once the server answers the 5.0 start/stop endpoints with a 404, so
  /// a pre-5.0 instance is not probed on every action.
  bool _usesLegacyStartStop = false;

  /// Creates the service for [instance].
  ///
  /// [browserManagedSession] tells whether a browser owns the session cookie,
  /// [pageUri] is the address the app is served from and [browserReachability]
  /// tells whether a server answers the browser at all; they default to the
  /// platform and are only passed by tests.
  QBittorrentService(
    this.instance, {
    Dio? dio,
    bool browserManagedSession = kIsWeb,
    Uri? pageUri,
    Future<bool> Function(String url) browserReachability = canBrowserReach,
  }) : _browserManagedSession = browserManagedSession,
       _pageUri = pageUri ?? Uri.base,
       _canBrowserReach = browserReachability,
       _candidateUrls = instance.connectionUrls,
       _activeUrl = instance.connectionUrls.first,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: instance.effectiveUrl,
               connectTimeout: instance.timeout(InstanceTimeout.normal),
               receiveTimeout: instance.timeout(InstanceTimeout.normal),
               headers: {for (final h in instance.headers) h.name: h.value},
             ),
           ) {
    _dio.interceptors.add(SecureLogInterceptor());
    _dio.interceptors.add(RequestDiagnosticsInterceptor(source: instance.id));
    // Normalise baseUrl to match the active candidate URL so the
    // relative-path shortcut in [_resolvePath] works.
    _dio.options.baseUrl = _activeUrl;
  }

  /// Authenticates with the qBittorrent API.
  ///
  /// When [baseUrl] is provided the login POST targets that URL (via
  /// [_resolvePath]) instead of the default Dio base URL, which enables
  /// cookie-mode auth to follow the active failover candidate.
  ///
  /// Selection of mode based on [Instance.apiKey]:
  /// - Empty → no managed auth; requests fall back to [Instance.headers] only.
  /// - No `:` → Bearer API key (qBittorrent ≥v5.2.0), no login request.
  /// - `username:password` → form-based login, stores returned SID cookie.
  ///
  /// In a browser, a login to another origin whose answer cannot be read
  /// fails with [BrowserCrossOriginBlockedError].
  Future<void> authenticate({String? baseUrl}) async {
    try {
      await _signIn(baseUrl: baseUrl);
    } on DioException catch (error) {
      if (await _isBlockedByBrowser(error, [baseUrl ?? _activeUrl])) {
        throw const BrowserCrossOriginBlockedError();
      }
      rethrow;
    }
  }

  /// Runs the login of [authenticate] and lets a connection failure through
  /// untouched, so [_request] can still fail over to another candidate URL.
  Future<void> _signIn({String? baseUrl}) async {
    if (instance.apiKey.isEmpty) {
      _isApiKey = false;
      logger.debug(
        '[QBittorrentService] No apiKey set; relying on custom headers only',
      );
      return;
    }
    if (!instance.apiKey.contains(':')) {
      _isApiKey = true;
      logger.debug('[QBittorrentService] Using API key authentication');
      return;
    }
    _isApiKey = false;

    final separatorIndex = instance.apiKey.indexOf(':');
    final username = instance.apiKey.substring(0, separatorIndex);
    final password = instance.apiKey.substring(separatorIndex + 1);

    logger.debug('[QBittorrentService] Authenticating as $username...');

    try {
      final loginPath = baseUrl != null
          ? _resolvePath('/api/v2/auth/login', baseUrl)
          : '/api/v2/auth/login';
      final response = await _dio.post(
        loginPath,
        data: FormData.fromMap({'username': username, 'password': password}),
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          validateStatus: (status) => true,
          extra: _browserManagedSession ? _browserCredentials : null,
        ),
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        final cookies = _browserManagedSession
            ? null
            : response.headers['set-cookie'];
        if (cookies != null && cookies.isNotEmpty) {
          final sidCookie = cookies.firstWhere((c) {
            final normalized = c.toLowerCase();
            return normalized.startsWith('sid=') ||
                normalized.startsWith('qbt_sid');
          }, orElse: () => '');
          if (sidCookie.isNotEmpty) {
            _sessionCookie = sidCookie.split(';')[0];
            _sessionGeneration++;
            logger.debug('[QBittorrentService] Authentication successful');
            return;
          }
        }
        if (response.statusCode == 204 ||
            response.data.toString().contains('Ok.')) {
          _hasBrowserSession = _browserManagedSession;
          _sessionGeneration++;
          logger.debug('[QBittorrentService] Auth Ok (No cookie returned)');
          return;
        }
      }

      // A rejected login comes back as `200 Fails.`, or as 401/403 once the IP
      // is banned. None of those carry anything worth showing, and the error
      // must never repeat the username or the URL.
      final status = response.statusCode;
      if (status == 200 || status == 204 || status == 401 || status == 403) {
        throw const UnauthorizedError(qbittorrentCredentialFailureMessage);
      }
      throw DioException.badResponse(
        statusCode: status ?? 0,
        requestOptions: response.requestOptions,
        response: response,
      );
    } catch (e) {
      logger.error('[QBittorrentService] Auth error', e);
      rethrow;
    }
  }

  /// Ensures the client is ready to make authenticated requests.
  ///
  /// Stateless modes (API key or custom-header-only) require no preparation —
  /// this is a no-op for them. Cookie mode acquires a session if none is held.
  /// [currentUrl] is forwarded to [_signIn] so the login POST reaches the
  /// correct candidate when the service has failed over to an alternative URL.
  Future<void> _ensureAuthenticated({String? currentUrl}) async {
    if (_isApiKey) return;
    if (instance.apiKey.isEmpty) return;
    if (!_hasSession) await _login(baseUrl: currentUrl);
  }

  /// Whether a session is held, by this service or by the browser.
  bool get _hasSession =>
      _browserManagedSession ? _hasBrowserSession : _sessionCookie != null;

  /// Request extras that make a browser send and store the session cookie on
  /// a cross-origin request. Ignored outside a browser.
  static const Map<String, dynamic> _browserCredentials = {
    'withCredentials': true,
  };

  /// Logs in, sharing one attempt between every caller that arrives while it
  /// runs, so they all see the same outcome.
  Future<void> _login({String? baseUrl}) async {
    final running = _loginInFlight;
    if (running != null) return running;
    final refusal = _refusal;
    if (refusal != null) throw refusal;
    final login = _signIn(baseUrl: baseUrl);
    _loginInFlight = login;
    try {
      await login;
    } on UnauthorizedError catch (error) {
      _refusal = error;
      rethrow;
    } finally {
      _loginInFlight = null;
    }
  }

  /// Replaces the session the server just rejected, at most once per
  /// rejection.
  ///
  /// Requests that were rejected together share a single login. A request that
  /// only now sees its 401/403, after another one already replaced the
  /// session of [rejectedGeneration], simply reuses the new session.
  Future<void> _renewSession({
    required int rejectedGeneration,
    String? baseUrl,
  }) async {
    final running = _loginInFlight;
    if (running != null) return running;
    if (_sessionGeneration != rejectedGeneration) return;
    logger.warning('[QBittorrentService] Session expired, logging in again');
    _sessionCookie = null;
    _hasBrowserSession = false;
    await _login(baseUrl: baseUrl);
  }

  /// Whether this instance signs in with a username and password, the only
  /// mode in which a rejected request can be fixed by logging in again.
  bool get _usesCookieSession => instance.apiKey.contains(':');

  /// Whether [status] means the server refused the credentials.
  bool _isAuthRejected(int? status) => status == 401 || status == 403;

  /// Whether [url] is on another origin than the page running the app.
  bool _isCrossOrigin(String url) {
    final target = _pageUri.resolve(url);
    return target.scheme != _pageUri.scheme ||
        target.host != _pageUri.host ||
        target.port != _pageUri.port;
  }

  /// Whether [error] is how a browser reports an answer it would not let the
  /// app read: a username and password request that failed without any
  /// response on every one of [urls], although a server on another origin
  /// among them does answer.
  ///
  /// qBittorrent sends no CORS headers and refuses a foreign `Origin`, and a
  /// request sent with credentials is also discarded when the server allows
  /// any origin (`*`) or does not allow credentials. The browser reports all
  /// of them, and a server that is down, as the same connection error, so the
  /// servers are probed: one that does not answer at all is an outage, which
  /// stays a connection error and can be retried. Every URL that failed is
  /// probed, not only the last one, because an alternative URL that is down
  /// says nothing about a primary the browser refused to read. Once a request
  /// was accepted the browser is known to read the answers, so a later
  /// connection error is the network or the server and stays as it is.
  Future<bool> _isBlockedByBrowser(
    DioException error,
    Iterable<String> urls,
  ) async {
    final unreadable =
        _browserManagedSession &&
        _usesCookieSession &&
        !_browserSessionProven &&
        error.type == DioExceptionType.connectionError;
    if (!unreadable) return false;
    final probes = await Future.wait([
      for (final url in urls.where(_isCrossOrigin))
        _canBrowserReach(_pageUri.resolve(url).toString()),
    ]);
    // Another request may have been accepted while the probes were running.
    return probes.contains(true) && !_browserSessionProven;
  }

  /// Makes an authenticated request.
  ///
  /// Only a 2xx answer is a success. A rejected session (401/403) is renewed
  /// and the request retried once; if it is rejected again the call fails with
  /// [UnauthorizedError] and does not log in any further. In a browser that
  /// second rejection means the session was not kept, so the call fails with
  /// [BrowserSessionUnavailableError] and so does every later one, until
  /// [allowAuthenticationRetry]; unless a request was already accepted, which
  /// proves the session is kept and leaves only that call failed. A
  /// cross-origin request the browser could not read fails the same lasting
  /// way with [BrowserCrossOriginBlockedError], unless a request was already
  /// accepted or the server does not answer at all: the connection error is
  /// then rethrown as it came, so a poll can retry once the server is back.
  /// Any other status
  /// throws a [DioException], so an action the server refused is never taken
  /// for one it performed.
  ///
  /// Safe read requests (GET) additionally fail over to the next candidate URL
  /// on a connection-level failure, mirroring [ApiClient]. Mutating requests
  /// never fail over: an add/pause/delete retried against an alternative host
  /// could duplicate side effects across distinct qBittorrent servers.
  Future<Response<T>> _request<T>(
    String path, {
    String method = 'GET',
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final allowFailover = method.toUpperCase() == 'GET';
    final attemptedUrls = <String>{};
    final unansweredUrls = <String>[];
    var currentUrl = _activeUrl;

    while (true) {
      attemptedUrls.add(currentUrl);
      try {
        final response = await _requestOnce<T>(
          _resolvePath(path, currentUrl),
          method: method,
          data: data,
          queryParameters: queryParameters,
          options: options,
          currentUrl: currentUrl,
        );
        final statusCode = response.statusCode;
        if (statusCode != null && statusCode >= 200 && statusCode < 300) {
          _activeUrl = currentUrl;
        }
        return response;
      } on DioException catch (error) {
        if (error.type == DioExceptionType.connectionError) {
          unansweredUrls.add(currentUrl);
        }
        final nextUrl = _nextCandidateUrl(attemptedUrls);
        if (!allowFailover || !_canFailOver(error) || nextUrl == null) {
          if (await _isBlockedByBrowser(error, unansweredUrls)) {
            throw _refusal = const BrowserCrossOriginBlockedError();
          }
          rethrow;
        }
        logger.warning(
          '[QBittorrentService] Connection failed, retrying with an '
          'alternative instance URL',
        );
        currentUrl = nextUrl;
      }
    }
  }

  /// Runs a single authenticated attempt against a resolved path.
  ///
  /// The cookie/API-key state is shared across candidate URLs because each
  /// candidate points to the same logical server. The status of every answer
  /// is judged here rather than by the HTTP client, so the outcome does not
  /// depend on how that client was configured. The body is read untyped
  /// because a rejection comes as plain text (`Forbidden`), which cannot be
  /// cast to [T]; only a successful answer is converted.
  Future<Response<T>> _requestOnce<T>(
    String resolvedPath, {
    String method = 'GET',
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    String? currentUrl,
  }) async {
    await _ensureAuthenticated(currentUrl: currentUrl);

    Future<Response<dynamic>> send() {
      final base = options ?? Options();
      final headers = <String, dynamic>{...?base.headers};
      if (_isApiKey) {
        headers['Authorization'] = 'Bearer ${instance.apiKey}';
      } else if (_sessionCookie != null) {
        headers['Cookie'] = _sessionCookie;
      }
      return _dio.request<dynamic>(
        resolvedPath,
        // A form that was already sent cannot be sent again.
        data: data is FormData ? data.clone() : data,
        queryParameters: queryParameters,
        options: base.copyWith(
          method: method,
          headers: headers,
          extra: _browserManagedSession && _usesCookieSession
              ? {...?base.extra, ..._browserCredentials}
              : null,
          validateStatus: (_) => true,
          responseType: _responseTypeFor<T>(base.responseType),
        ),
      );
    }

    final usedGeneration = _sessionGeneration;
    var response = await send();
    if (_isAuthRejected(response.statusCode)) {
      if (!_usesCookieSession) throw const UnauthorizedError();
      await _renewSession(
        rejectedGeneration: usedGeneration,
        baseUrl: currentUrl,
      );
      response = await send();
      if (_isAuthRejected(response.statusCode)) {
        if (!_browserManagedSession || _browserSessionProven) {
          throw const UnauthorizedError(qbittorrentCredentialFailureMessage);
        }
        _hasBrowserSession = false;
        throw _refusal = const BrowserSessionUnavailableError();
      }
    }

    final status = response.statusCode;
    if (status != null && status >= 200 && status < 300) {
      _ensureExpectedBody<T>(response);
      if (_browserManagedSession && _usesCookieSession) {
        _browserSessionProven = true;
      }
      return Response<T>(
        data: response.data as T?,
        requestOptions: response.requestOptions,
        headers: response.headers,
        statusCode: response.statusCode,
        statusMessage: response.statusMessage,
        isRedirect: response.isRedirect,
        redirects: response.redirects,
        extra: response.extra,
      );
    }
    throw DioException.badResponse(
      statusCode: status ?? 0,
      requestOptions: response.requestOptions,
      response: response,
    );
  }

  /// Rejects a body that is not [T] before the session or fallback URL is
  /// treated as proven.
  ///
  /// A reverse proxy or captive portal can answer an API path with `200` and
  /// an HTML login page. String endpoints such as `/app/version` would
  /// otherwise accept that page, and list endpoints would throw a raw
  /// [TypeError]. Empty bodies and legitimate plain text stay accepted.
  void _ensureExpectedBody<T>(Response<dynamic> response) {
    final data = response.data;
    final htmlType = _isHtmlContentType(response.headers.value('content-type'));
    if (htmlType && !_isEmptyBody(data)) {
      _rejectUnexpectedBody(response);
    }
    if (data is String &&
        data.trim().isNotEmpty &&
        SensitiveDataRedactor.looksLikeHtml(data)) {
      _rejectUnexpectedBody(response);
    }
    if (data == null || data is T) return;
    _rejectUnexpectedBody(response);
  }

  /// Whether [contentType] declares an HTML document.
  bool _isHtmlContentType(String? contentType) {
    if (contentType == null || contentType.isEmpty) return false;
    final mime = contentType.split(';').first.trim().toLowerCase();
    return mime == 'text/html' || mime == 'application/xhtml+xml';
  }

  /// Whether [data] is an empty successful body.
  bool _isEmptyBody(dynamic data) {
    if (data == null) return true;
    if (data is String) return data.trim().isEmpty;
    if (data is List) return data.isEmpty;
    return false;
  }

  /// Logs an unexpected body and throws [UnexpectedResponseError].
  Never _rejectUnexpectedBody(Response<dynamic> response) {
    final contentType = response.headers.value('content-type');
    logger.warning(
      '[QBittorrentService] Unexpected response body '
      '(${response.data.runtimeType}, ${contentType ?? 'no content type'})',
    );
    throw const UnexpectedResponseError();
  }

  /// The response type Dio would pick for a request typed as [T].
  ///
  /// Requests are sent untyped, so this repeats Dio's own choice: plain text
  /// for [String], JSON otherwise, unless bytes or a stream were asked for.
  ResponseType? _responseTypeFor<T>(ResponseType? requested) {
    if (requested == ResponseType.bytes || requested == ResponseType.stream) {
      return requested;
    }
    return T == String ? ResponseType.plain : ResponseType.json;
  }

  /// Resolves [path] against [baseUrl]. When the candidate differs from the
  /// shared Dio base URL, an absolute URL is returned so the request runs
  /// against the fallback without mutating [_dio.options.baseUrl].
  String _resolvePath(String path, String baseUrl) {
    if (baseUrl == _dio.options.baseUrl) return path;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final separator = baseUrl.endsWith('/') || path.startsWith('/') ? '' : '/';
    return '$baseUrl$separator$path';
  }

  /// Returns the first candidate URL not yet attempted, if any.
  String? _nextCandidateUrl(Set<String> attemptedUrls) {
    return _candidateUrls
        .where((candidate) => !attemptedUrls.contains(candidate))
        .firstOrNull;
  }

  /// Whether a [DioException] justifies trying an alternative URL.
  bool _canFailOver(DioException error) {
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout;
  }

  /// Gets the list of torrents.
  ///
  /// [filter] can be 'all', 'downloading', 'seeding', 'completed', 'paused', 'active', 'inactive', 'resumed', 'stalled', 'stalled_uploading', 'stalled_downloading', 'errored'.
  /// [sort] defaults to 'priority' to match qBittorrent's default queue order.
  Future<List<Torrent>> getTorrents({
    String filter = 'all',
    String sort = 'priority',
    bool reverse = true,
  }) async {
    try {
      final response = await _request<List>(
        '/api/v2/torrents/info',
        queryParameters: {
          'filter': filter,
          'sort': sort,
          'reverse': reverse.toString(),
        },
      );

      if (response.statusCode == 200 && response.data != null) {
        return response.data!
            .map((json) => Torrent.fromJson(json as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      logger.error('[QBittorrentService] Failed to get torrents', e);
      rethrow;
    }
  }

  /// Adds torrents via URLs (Magnet or HTTP).
  Future<void> addTorrentUrl(AddTorrentRequest request) async {
    if (request.urls == null) {
      throw Exception('URLs are required for addTorrentUrl');
    }

    try {
      final formData = FormData.fromMap(request.toFormFields());

      await _request('/api/v2/torrents/add', method: 'POST', data: formData);

      logger.info('[QBittorrentService] Added torrent via URL');
    } catch (e) {
      logger.error('[QBittorrentService] Failed to add torrent (URL)', e);
      rethrow;
    }
  }

  /// Adds torrent via .torrent file.
  Future<void> addTorrentFile(AddTorrentRequest request) async {
    if (!request.hasTorrentFile) {
      throw Exception('A torrent file is required for addTorrentFile');
    }

    try {
      final formMap = request.toFormFields();

      // qBittorrent expects 'torrents' for file upload in API v2
      final formData = FormData.fromMap({
        'torrents': await _torrentFilePart(request),
        ...formMap,
      });

      await _request('/api/v2/torrents/add', method: 'POST', data: formData);

      logger.info('[QBittorrentService] Added torrent via File');
    } catch (e) {
      logger.error('[QBittorrentService] Failed to add torrent (File)', e);
      rethrow;
    }
  }

  /// Builds the upload part of the .torrent file in [request].
  ///
  /// Bytes are preferred: reading from a path needs `dart:io`, which the web
  /// build does not have.
  Future<MultipartFile> _torrentFilePart(AddTorrentRequest request) async {
    final bytes = request.torrentFileBytes;
    final path = request.torrentFilePath;
    if (bytes != null) {
      final name =
          request.torrentFileName ??
          (path == null ? 'file.torrent' : p.basename(path));
      return MultipartFile.fromBytes(bytes, filename: name);
    }
    return MultipartFile.fromFile(path!, filename: p.basename(path));
  }

  /// Pauses the specified torrents.
  ///
  /// [hashes] List of torrent hashes to pause.
  /// Throws if the API request fails.
  /// Returns a Future that completes when the action is acknowledged by the server.
  Future<void> pauseTorrents(List<String> hashes) {
    return _halt(
      hashes,
      path: '/api/v2/torrents/stop',
      legacyPath: '/api/v2/torrents/pause',
    );
  }

  /// Resumes the specified torrents.
  ///
  /// [hashes] List of torrent hashes to resume.
  /// Throws if the API request fails.
  /// Returns a Future that completes when the action is acknowledged by the server.
  Future<void> resumeTorrents(List<String> hashes) {
    return _halt(
      hashes,
      path: '/api/v2/torrents/start',
      legacyPath: '/api/v2/torrents/resume',
    );
  }

  /// Posts [hashes] to [path], retrying on [legacyPath] when the server does
  /// not serve it.
  ///
  /// qBittorrent 5 renamed `pause`/`resume` to `stop`/`start` and dropped the
  /// old names, while 4.x only ever had the old ones. A 404 or 405 means the
  /// request had no effect, so trying the other name cannot act twice.
  Future<void> _halt(
    List<String> hashes, {
    required String path,
    required String legacyPath,
  }) async {
    final data = {'hashes': hashes.join('|')};
    if (!_usesLegacyStartStop) {
      try {
        await _request(
          path,
          method: 'POST',
          data: data,
          options: Options(contentType: Headers.formUrlEncodedContentType),
        );
        return;
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status != 404 && status != 405) rethrow;
      }
      logger.info(
        '[QBittorrentService] $path is unavailable, falling back to the '
        'pre-5.0 endpoints',
      );
      _usesLegacyStartStop = true;
    }

    await _request(
      legacyPath,
      method: 'POST',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  /// Deletes the specified torrents.
  ///
  /// [hashes] List of torrent hashes to delete.
  /// [deleteFiles] If true, also deletes the downloaded files on disk.
  /// Throws if the API request fails.
  /// Returns a Future that completes when the action is acknowledged by the server.
  Future<void> deleteTorrents(
    List<String> hashes, {
    bool deleteFiles = false,
  }) async {
    await _request(
      '/api/v2/torrents/delete',
      method: 'POST',
      data: {'hashes': hashes.join('|'), 'deleteFiles': deleteFiles.toString()},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  /// Rechecks the specified torrents.
  ///
  /// [hashes] List of torrent hashes to recheck.
  /// Throws if the API request fails.
  /// Returns a Future that completes when the action is acknowledged by the server.
  Future<void> recheckTorrents(List<String> hashes) async {
    await _request(
      '/api/v2/torrents/recheck',
      method: 'POST',
      data: {'hashes': hashes.join('|')},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  /// Tests connection and returns app version info.
  Future<Map<String, dynamic>> testConnection() async {
    // Get version — _request authenticates against the active candidate URL.
    final versionResp = await _request<String>('/api/v2/app/version');
    final apiVersionResp = await _request<String>('/api/v2/app/webapiVersion');

    return {
      'version': versionResp.data,
      'apiVersion': apiVersionResp.data,
      'status': 'Connected',
    };
  }

  /// Gets the list of files for a specific torrent.
  Future<List<TorrentFile>> getTorrentFiles(String hash) async {
    try {
      final response = await _request<List>(
        '/api/v2/torrents/files',
        queryParameters: {'hash': hash},
      );

      if (response.statusCode == 200 && response.data != null) {
        // The API returns a list of files without explicit indices, so we use the list index.
        return response.data!.asMap().entries.map((entry) {
          return TorrentFile.fromJson(
            entry.value as Map<String, dynamic>,
            entry.key,
          );
        }).toList();
      }
      return [];
    } catch (e) {
      logger.error('[QBittorrentService] Failed to get torrent files', e);
      rethrow;
    }
  }

  /// Downloads the `.torrent` file of the torrent identified by [hash].
  ///
  /// Calls `GET /api/v2/torrents/export`, available from qBittorrent 4.5.0;
  /// older servers answer 404, which surfaces as a [DioException].
  Future<Uint8List> exportTorrent(String hash) async {
    final response = await _request<List<int>>(
      '/api/v2/torrents/export',
      queryParameters: {'hash': hash},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const []);
  }

  /// Gets the announce trackers for a specific torrent.
  ///
  /// Calls `GET /api/v2/torrents/trackers`. The list also includes the DHT,
  /// PeX, and LSD rows qBittorrent reports alongside real announce URLs.
  /// Tracker URLs are not logged: private announce links can embed a passkey.
  Future<List<TorrentTracker>> getTorrentTrackers(String hash) async {
    try {
      final response = await _request<List>(
        '/api/v2/torrents/trackers',
        queryParameters: {'hash': hash},
      );

      if (response.statusCode == 200 && response.data != null) {
        return [
          for (final entry in response.data!)
            if (entry is Map<String, dynamic>)
              TorrentTracker.fromJson(entry)
            else if (entry is Map)
              TorrentTracker.fromJson(Map<String, dynamic>.from(entry)),
        ];
      }
      return [];
    } catch (e) {
      logger.error('[QBittorrentService] Failed to get torrent trackers', e);
      rethrow;
    }
  }

  /// Gets the list of peers connected to a specific torrent.
  ///
  /// Calls `GET /api/v2/sync/torrentPeers`, whose response nests a `peers` map
  /// keyed by "ip:port".
  Future<List<TorrentPeer>> getTorrentPeers(String hash) async {
    try {
      final response = await _request<Map<String, dynamic>>(
        '/api/v2/sync/torrentPeers',
        queryParameters: {'hash': hash},
      );

      if (response.statusCode == 200 && response.data != null) {
        final peersMap = response.data!['peers'];
        if (peersMap is! Map<String, dynamic>) return [];
        return peersMap.entries
            .map(
              (entry) => TorrentPeer.fromJson(
                entry.value as Map<String, dynamic>,
                entry.key,
              ),
            )
            .toList();
      }
      return [];
    } catch (e) {
      logger.error('[QBittorrentService] Failed to get torrent peers', e);
      rethrow;
    }
  }

  /// Sets the priority of files within a torrent.
  ///
  /// [hash] The torrent hash.
  /// [fileIndices] List of file indices to update.
  /// [priority] The new priority value (e.g., 0 for skip, 1 for normal, 6 for high).
  Future<void> setFilePriority(
    String hash,
    List<int> fileIndices,
    int priority,
  ) async {
    try {
      if (fileIndices.isEmpty) return;

      await _request(
        '/api/v2/torrents/filePrio',
        method: 'POST',
        data: {
          'hash': hash,
          'id': fileIndices.join('|'),
          'priority': priority.toString(),
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
    } catch (e) {
      logger.error('[QBittorrentService] Failed to set file priority', e);
      rethrow;
    }
  }

  /// Sets the download location for torrents.
  ///
  /// [hashes] List of torrent hashes.
  /// [location] The new absolute path.
  Future<void> setTorrentLocation(List<String> hashes, String location) async {
    if (location.trim().isEmpty) {
      throw Exception('Location path cannot be empty');
    }

    try {
      await _request(
        '/api/v2/torrents/setLocation',
        method: 'POST',
        data: {'hashes': hashes.join('|'), 'location': location},
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
    } catch (e) {
      logger.error('[QBittorrentService] Failed to set torrent location', e);
      rethrow;
    }
  }

  /// Gets the system status including version information.
  Future<InstanceStatus> getSystemStatus() async {
    // _request authenticates against the active candidate URL, so this keeps
    // working after a failover instead of hitting the dead primary.
    final versionResp = await _request<String>('/api/v2/app/version');

    return InstanceStatus(
      appName: 'qBittorrent',
      instanceName: instance.label,
      version: versionResp.data ?? 'Unknown',
      authentication: 'Basic',
    );
  }

  /// Gets the list of categories.
  ///
  /// Returns a list of category names available in qBittorrent.
  Future<List<String>> getCategories() async {
    try {
      final response = await _request<Map<String, dynamic>>(
        '/api/v2/torrents/categories',
      );

      if (response.statusCode == 200 && response.data != null) {
        // API returns a map where keys are category names
        return response.data!.keys.toList();
      }
      return [];
    } catch (e, stackTrace) {
      logger.error(
        '[QBittorrentService] Failed to get categories',
        e,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Gets the list of tags.
  ///
  /// Returns a list of tag names available in qBittorrent.
  Future<List<String>> getTags() async {
    try {
      final response = await _request<List>('/api/v2/torrents/tags');

      if (response.statusCode == 200 && response.data != null) {
        // API returns a list of tag names
        return response.data!.map((tag) => tag.toString()).toList();
      }
      return [];
    } catch (e, stackTrace) {
      logger.error('[QBittorrentService] Failed to get tags', e, stackTrace);
      rethrow;
    }
  }
}
