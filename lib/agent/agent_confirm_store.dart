import 'dart:math';

import 'agent_constants.dart';
import 'agent_error.dart';

/// Immutable snapshot of a pending two-step destructive action bound to a
/// single-use confirmation token.
class AgentConfirmRecord {
  final String token;
  final String action;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? qbittorrentInstanceId;
  final int? minimumSeedingDays;

  /// Opaque fingerprint of the effective destination configuration (endpoint,
  /// type and credentials), never the raw secret values.
  final String? destinationFingerprint;
  final List<String> targets;
  final Set<String> belowThresholdHashes;
  final Map<String, dynamic> params;

  const AgentConfirmRecord({
    required this.token,
    required this.action,
    required this.createdAt,
    required this.expiresAt,
    this.qbittorrentInstanceId,
    this.minimumSeedingDays,
    this.destinationFingerprint,
    required this.targets,
    this.belowThresholdHashes = const {},
    this.params = const {},
  });
}

/// In-memory store for single-use, 60-second destructive action confirmation
/// tokens.
///
/// Tokens live exclusively in memory, so restarting the server invalidates
/// every issued token automatically. Each token binds the resolved target set,
/// active qBittorrent instance, effective destination fingerprint,
/// `minimumSeedingDays`, explicit parameters, and the frozen below-threshold
/// seeding set computed during step 1.
class AgentConfirmStore {
  final Duration ttl;
  final DateTime Function() _clock;
  final Random _random;
  final Map<String, AgentConfirmRecord> _records = {};

  AgentConfirmStore({
    this.ttl = agentConfirmTokenTtl,
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// Issues a fresh single-use confirmation token bound to the provided state.
  AgentConfirmRecord issue({
    required String action,
    required List<String> targets,
    String? qbittorrentInstanceId,
    int? minimumSeedingDays,
    String? destinationFingerprint,
    Set<String> belowThresholdHashes = const {},
    Map<String, dynamic> params = const {},
  }) {
    _pruneExpired();
    final now = _clock();
    final token = _generateToken();
    final canonicalTargets = List<String>.unmodifiable(
      List<String>.from(targets)..sort(),
    );
    final record = AgentConfirmRecord(
      token: token,
      action: action,
      createdAt: now,
      expiresAt: now.add(ttl),
      qbittorrentInstanceId: qbittorrentInstanceId,
      minimumSeedingDays: minimumSeedingDays,
      destinationFingerprint: destinationFingerprint,
      targets: canonicalTargets,
      belowThresholdHashes: Set<String>.unmodifiable({
        for (final h in belowThresholdHashes) h.toLowerCase(),
      }),
      params: Map<String, dynamic>.unmodifiable(params),
    );
    _records[token] = record;
    return record;
  }

  /// Returns the live, unexpired record for [token] without checking context
  /// bindings, consuming it or throwing. Used to resolve which instance's
  /// current configuration must be checked before calling [consume].
  AgentConfirmRecord? peek(String token) {
    final record = _records[token];
    if (record == null || _clock().isAfter(record.expiresAt)) return null;
    return record;
  }

  /// Returns the live, unexpired record for [token] only when it is still
  /// bound to the supplied context, without consuming it or throwing.
  ///
  /// Used for pre-flight checks that must reject a request while leaving the
  /// single-use token available for a corrected retry (for example, a seeding
  /// threshold race that requires an explicit `seedingAction`). Unknown,
  /// expired, or mismatched tokens return `null`; callers still go through
  /// [consume] so binding failures burn the token as usual.
  AgentConfirmRecord? peekBound({
    required String token,
    required String action,
    String? currentQBittorrentInstanceId,
    int? currentMinimumSeedingDays,
    String? currentDestinationFingerprint,
    List<String>? expectedTargets,
    Map<String, dynamic>? expectedParams,
  }) {
    final record = _records[token];
    if (record == null) return null;
    if (_clock().isAfter(record.expiresAt)) return null;
    final bindingError = _bindingError(
      record: record,
      action: action,
      currentQBittorrentInstanceId: currentQBittorrentInstanceId,
      currentMinimumSeedingDays: currentMinimumSeedingDays,
      currentDestinationFingerprint: currentDestinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: expectedParams,
    );
    if (bindingError != null) return null;
    return record;
  }

  /// Validates and consumes [token] in one step.
  ///
  /// Throws:
  /// - [AgentErrorCode.confirmTokenExpired] when the token has exceeded [ttl];
  /// - [AgentErrorCode.confirmTokenMismatch] when the token is unknown,
  ///   already consumed, belongs to a different action, or any bound context
  ///   (`qbittorrentInstanceId`, `minimumSeedingDays`, `destinationFingerprint`,
  ///   targets, or explicit params) changed. Every binding mismatch burns the
  ///   token so a failed confirmation cannot be replayed with corrected
  ///   parameters.
  /// - Any error thrown by [validateBeforeConsume]; in that case the token is
  ///   kept for a corrected retry (used for missing seeding decisions and
  ///   threshold races).
  AgentConfirmRecord consume({
    required String token,
    required String action,
    String? currentQBittorrentInstanceId,
    int? currentMinimumSeedingDays,
    String? currentDestinationFingerprint,
    List<String>? expectedTargets,
    Map<String, dynamic>? expectedParams,
    void Function(AgentConfirmRecord record)? validateBeforeConsume,
  }) {
    final record = _records[token];
    if (record == null) {
      throw AgentError.confirmTokenMismatch(
        'Confirmation token is unknown or has already been used.',
      );
    }

    final now = _clock();
    if (now.isAfter(record.expiresAt)) {
      _records.remove(token);
      throw AgentError.confirmTokenExpired();
    }

    final bindingError = _bindingError(
      record: record,
      action: action,
      currentQBittorrentInstanceId: currentQBittorrentInstanceId,
      currentMinimumSeedingDays: currentMinimumSeedingDays,
      currentDestinationFingerprint: currentDestinationFingerprint,
      expectedTargets: expectedTargets,
      expectedParams: expectedParams,
    );
    if (bindingError != null) {
      _records.remove(token);
      throw bindingError;
    }

    validateBeforeConsume?.call(record);

    _records.remove(token);
    return record;
  }

  AgentError? _bindingError({
    required AgentConfirmRecord record,
    required String action,
    String? currentQBittorrentInstanceId,
    int? currentMinimumSeedingDays,
    String? currentDestinationFingerprint,
    List<String>? expectedTargets,
    Map<String, dynamic>? expectedParams,
  }) {
    if (record.action != action) {
      return AgentError.confirmTokenMismatch(
        'Confirmation token was issued for "${record.action}", not "$action".',
        details: {'expectedAction': record.action, 'actualAction': action},
      );
    }

    if (record.qbittorrentInstanceId != null &&
        record.qbittorrentInstanceId != currentQBittorrentInstanceId) {
      return AgentError.confirmTokenMismatch(
        'Active qBittorrent instance changed; confirmation token invalidated.',
      );
    }

    if (record.minimumSeedingDays != null &&
        record.minimumSeedingDays != currentMinimumSeedingDays) {
      return AgentError.confirmTokenMismatch(
        'minimumSeedingDays changed; confirmation token invalidated.',
      );
    }

    if (record.destinationFingerprint != null &&
        record.destinationFingerprint != currentDestinationFingerprint) {
      return AgentError.confirmTokenMismatch(
        'Destination configuration changed; confirmation token invalidated.',
      );
    }

    if (expectedTargets != null) {
      final canonicalExpected = List<String>.from(expectedTargets)..sort();
      if (!_listEquals(record.targets, canonicalExpected)) {
        return AgentError.confirmTokenMismatch(
          'Targets do not match the confirmation token.',
        );
      }
    }

    if (expectedParams != null) {
      for (final entry in expectedParams.entries) {
        if (record.params[entry.key] != entry.value) {
          return AgentError.confirmTokenMismatch(
            'Parameter "${entry.key}" does not match the confirmation token.',
            details: {'parameter': entry.key},
          );
        }
      }
    }

    return null;
  }

  /// Drops all pending confirmation tokens.
  void invalidateAll() {
    _records.clear();
  }

  int get pendingCount => _records.length;

  void _pruneExpired() {
    final now = _clock();
    _records.removeWhere((_, record) => now.isAfter(record.expiresAt));
  }

  String _generateToken() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
