import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/services/app_log_history.dart';
import '../../core/services/log_access_reader.dart';
import '../../core/services/log_access_redactor.dart';
import '../../core/services/log_access_server.dart';
import '../../core/services/logger_service.dart';
import '../../domain/models/models.dart';
import 'advanced_providers.dart';
import 'data_providers.dart';
import 'instances_provider.dart';
import 'network_status_provider.dart';

/// How long the log access stays open.
const logAccessDuration = Duration(minutes: 30);

/// Why the log access is closed although the user did not close it.
enum LogAccessNotice {
  /// The device has no Wi-Fi or Ethernet address.
  noLocalNetwork,

  /// The time limit was reached.
  expired,

  /// The device left the network the access was opened on.
  networkChanged,

  /// The server could not be opened.
  failed,
}

/// Current state of the temporary log access.
class LogAccessState extends Equatable {
  /// Creates a closed state, with a [notice] when it did not close by choice.
  const LogAccessState.closed({this.notice, this.isOpening = false})
    : endpoint = null,
      token = null,
      expiresAt = null;

  /// Creates an open state.
  const LogAccessState.open({
    required Uri this.endpoint,
    required String this.token,
    required DateTime this.expiresAt,
  }) : notice = null,
       isOpening = false;

  /// Address of the MCP server while it is open.
  final Uri? endpoint;

  /// Token the client must send while the server is open.
  final String? token;

  /// When the server closes by itself.
  final DateTime? expiresAt;

  /// Why the access closed, or `null` when the user closed it.
  final LogAccessNotice? notice;

  /// Whether the server is being opened.
  final bool isOpening;

  /// Whether clients can connect.
  bool get isOpen => endpoint != null;

  /// Configuration to paste into an MCP client.
  String get clientConfiguration => const JsonEncoder.withIndent('  ').convert({
    'mcpServers': {
      'arrmate-logs': {
        'type': 'http',
        'url': '$endpoint',
        'headers': {'Authorization': 'Bearer $token'},
      },
    },
  });

  /// Never includes [token], so logging the state cannot leak it.
  @override
  String toString() => 'LogAccessState(isOpen: $isOpen, notice: $notice)';

  @override
  List<Object?> get props => [endpoint, token, expiresAt, notice, isOpening];
}

/// Creates the server that answers with [LogAccessReader].
final logAccessServerFactoryProvider =
    Provider<LogAccessServer Function(LogAccessReader reader)>(
      (ref) => LogAccessServer.new,
    );

/// Keeps the screen on while the log access is open.
///
/// Mobile systems suspend the app, and with it the server, when the screen
/// turns off.
final logAccessWakelockProvider =
    Provider<Future<void> Function({required bool enable})>(
      (ref) => WakelockPlus.toggle,
    );

/// Provider of the temporary log access, which outlives the logs screen so the
/// user can reproduce a problem while an agent reads the logs.
final logAccessProvider = NotifierProvider<LogAccessNotifier, LogAccessState>(
  LogAccessNotifier.new,
);

/// Opens, watches and closes the temporary log access.
class LogAccessNotifier extends Notifier<LogAccessState> {
  static const _networkSettleDelay = Duration(seconds: 2);

  LogAccessServer? _server;
  AppLogHistory? _history;
  AppLifecycleListener? _lifecycle;
  ProviderSubscription<Object?>? _network;
  Future<void> Function({required bool enable})? _wakelock;
  Timer? _expiration;

  @override
  LogAccessState build() {
    ref.onDispose(() => unawaited(_release()));
    return const LogAccessState.closed();
  }

  /// Opens the server for [logAccessDuration] with a new token.
  Future<void> open() async {
    if (state.isOpen || state.isOpening) return;
    state = const LogAccessState.closed(isOpening: true);
    final token = _createToken();
    final expiresAt = DateTime.now().add(logAccessDuration);
    final history = _history = AppLogHistory(logger);
    final server = _server = ref.read(logAccessServerFactoryProvider)(
      LogAccessReader(
        sources: () => _sources(history),
        redactor: () => LogAccessRedactor([
          token,
          ..._instances.expand(_secretsOf),
        ], knownHosts: _instances.expand(_hostsOf)),
      ),
    );
    try {
      final endpoint = await server.open(token: token, expiresAt: expiresAt);
      _watch();
      state = LogAccessState.open(
        endpoint: endpoint,
        token: token,
        expiresAt: expiresAt,
      );
      logger.info('[LogAccess] Opened until $expiresAt');
    } on NoLocalNetworkException {
      await _close(LogAccessNotice.noLocalNetwork);
    } catch (error, stackTrace) {
      logger.error('[LogAccess] Could not open the server', error, stackTrace);
      await _close(LogAccessNotice.failed);
    }
  }

  /// Closes the server and discards its token.
  Future<void> close() => _close(null);

  /// Closes the access when it no longer holds and recovers a server whose
  /// socket the system closed while the app was suspended.
  Future<void> verify() async {
    final server = _server;
    final expiresAt = state.expiresAt;
    if (server == null || expiresAt == null) return;
    if (!DateTime.now().isBefore(expiresAt)) {
      return _close(LogAccessNotice.expired);
    }
    try {
      if (!await server.hasNetworkAddress()) {
        if (server == _server) await _close(LogAccessNotice.networkChanged);
        return;
      }
      if (server == _server) await server.restoreIfUnreachable();
    } catch (error, stackTrace) {
      logger.error('[LogAccess] Could not recover', error, stackTrace);
      if (server == _server) await _close(LogAccessNotice.failed);
    }
  }

  void _watch() {
    _expiration = Timer(
      logAccessDuration,
      () => unawaited(_close(LogAccessNotice.expired)),
    );
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(verify()));
    _network = ref.listen(
      networkAvailabilityProvider,
      (_, _) => unawaited(_verifySettledNetwork()),
    );
    _wakelock = ref.read(logAccessWakelockProvider);
    unawaited(_keepScreenOn(true));
  }

  Future<void> _verifySettledNetwork() async {
    await Future<void>.delayed(_networkSettleDelay);
    await verify();
  }

  Future<void> _close(LogAccessNotice? notice) async {
    state = LogAccessState.closed(notice: notice);
    logger.info('[LogAccess] Closed (${notice?.name ?? 'by the user'})');
    await _release();
  }

  Future<void> _release() async {
    final server = _server;
    unawaited(_keepScreenOn(false));
    _server = null;
    _expiration?.cancel();
    _expiration = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _network?.close();
    _network = null;
    _wakelock = null;
    _history?.dispose();
    _history = null;
    await server?.close();
  }

  Future<void> _keepScreenOn(bool enable) async {
    try {
      await _wakelock?.call(enable: enable);
    } catch (error, stackTrace) {
      logger.warning(
        '[LogAccess] Could not change the screen wakelock',
        error,
        stackTrace,
      );
    }
  }

  List<LogSource> _sources(AppLogHistory history) => [
    LogSource(id: 'app', name: 'Arrmate', service: 'app', load: history.load),
    for (final instance in ref.read(arrLogInstancesProvider))
      LogSource(
        id: instance.id,
        name: instance.label.isEmpty ? instance.type.label : instance.label,
        service: instance.type.label,
        load: _loaderOf(instance),
      ),
  ];

  LogSourceLoader _loaderOf(Instance instance) =>
      instance.type == InstanceType.radarr
      ? ref.read(movieRepositoryForInstanceProvider(instance)).getLogs
      : ref.read(seriesRepositoryForInstanceProvider(instance)).getLogs;

  List<Instance> get _instances => ref.read(instancesProvider).instances;

  static Iterable<String> _secretsOf(Instance instance) => [
    instance.apiKey,
    ?instance.ownedApiKey,
    ?instance.userSession?.accessToken,
    for (final header in instance.headers) header.value,
  ];

  static Iterable<String> _hostsOf(Instance instance) => [
    for (final url in instance.connectionUrls) ?Uri.tryParse(url)?.host,
  ];

  static String _createToken() {
    final random = Random.secure();
    return [
      for (var index = 0; index < 32; index++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
