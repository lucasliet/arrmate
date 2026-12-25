import '../core/network/api_error.dart';
import 'agent_error.dart';

/// Prevents agent `torrents.*` calls from retrying qBittorrent authentication
/// after an [UnauthorizedError], even after an `autoDispose` provider rebuilds
/// (whose `build()` calls `allowAuthenticationRetry()`).
///
/// The lock stays active for the offending qBittorrent instance until either:
/// - the active qBittorrent instance changes, or
/// - the caller invokes `torrents.retryAuth` explicitly.
class AgentQBittorrentAuthLock {
  String? _lockedInstanceId;
  UnauthorizedError? _cachedError;

  /// Returns `true` when [instanceId] is currently locked due to a previous
  /// [UnauthorizedError].
  bool isLockedFor(String instanceId) =>
      _lockedInstanceId == instanceId && _cachedError != null;

  /// Throws a cached [AgentError.upstreamUnauthorized] when [instanceId] is
  /// locked.
  ///
  /// Automatically clears the lock if the active instance switched to a
  /// different id.
  void ensureAllowed(String instanceId) {
    if (_lockedInstanceId != null && _lockedInstanceId != instanceId) {
      clear();
      return;
    }
    final error = _cachedError;
    if (_lockedInstanceId == instanceId && error != null) {
      throw AgentError.upstreamUnauthorized(error.message, {
        'cachedAuthLock': true,
        'instanceId': instanceId,
      });
    }
  }

  /// Records an [UnauthorizedError] for [instanceId].
  void recordUnauthorized(String instanceId, UnauthorizedError error) {
    _lockedInstanceId = instanceId;
    _cachedError = error;
  }

  /// Clears any cached authentication lock (for example via `torrents.retryAuth`
  /// or when switching instances).
  void clear() {
    _lockedInstanceId = null;
    _cachedError = null;
  }
}
