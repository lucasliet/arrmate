import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_constants.dart';

/// Keeps short-lived [ProviderSubscription]s for `autoDispose` providers so
/// repeated agent reads reuse already-loaded state while still releasing
/// resources after [ttl] of inactivity.
class AgentProviderCache {
  final ProviderContainer _container;
  final Duration ttl;
  final Map<Object, _CachedSubscription> _entries = {};

  AgentProviderCache(
    this._container, {
    this.ttl = agentProviderSubscriptionTtl,
  });

  /// Ensures [provider] has an active subscription (refreshing its TTL) and
  /// returns the current value read from [provider].
  T keepAliveAndRead<T>(ProviderListenable<T> provider) {
    _touch(provider);
    return _container.read(provider);
  }

  /// Ensures an async [provider] has an active subscription (refreshing its
  /// TTL) and awaits its `.future`.
  Future<T> keepAliveAndReadFuture<T>(
    ProviderListenable<AsyncValue<T>> provider,
    ProviderListenable<Future<T>> futureProvider,
  ) async {
    _touch(provider);
    return _container.read(futureProvider);
  }

  /// Closes the cached subscription for [provider], if any.
  void evict(Object provider) {
    final existing = _entries.remove(provider);
    existing?.close();
  }

  /// Closes all cached subscriptions.
  void dispose() {
    for (final entry in _entries.values) {
      entry.close();
    }
    _entries.clear();
  }

  void _touch<T>(ProviderListenable<T> provider) {
    final existing = _entries[provider];
    if (existing != null) {
      existing.resetTimer(ttl, () => evict(provider));
      return;
    }
    final subscription = _container.listen<T>(
      provider,
      (_, _) {},
      fireImmediately: false,
    );
    final entry = _CachedSubscription(subscription);
    entry.resetTimer(ttl, () => evict(provider));
    _entries[provider] = entry;
  }
}

class _CachedSubscription {
  final ProviderSubscription<dynamic> subscription;
  Timer? _timer;

  _CachedSubscription(this.subscription);

  void resetTimer(Duration ttl, void Function() onExpire) {
    _timer?.cancel();
    _timer = Timer(ttl, onExpire);
  }

  void close() {
    _timer?.cancel();
    _timer = null;
    subscription.close();
  }
}
