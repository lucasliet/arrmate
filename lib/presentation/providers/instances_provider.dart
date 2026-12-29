import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/instance_connection_resolver.dart';
import '../../core/security/credential_vault.dart';
import '../../core/security/vault_key_store.dart';
import '../../core/services/jellyfin_session_service.dart';
import '../../core/services/logger_service.dart';
import '../../core/services/remote_notification_setup_service.dart';
import '../../domain/models/models.dart';
import 'data_providers.dart';
import 'jellyfin_session_state_provider.dart';
import 'settings_provider.dart';
import '../l10n/core_labels.dart';

/// Actual stages of validating and persisting an instance.
enum InstanceSavePhase { preparingCredentials, validating, saving }

/// Provider for resolving the reachable URL of configured instances.
final instanceConnectionResolverProvider = Provider<InstanceConnectionResolver>(
  (ref) => InstanceConnectionResolver(),
);

/// Encrypts instance secrets before they are written to preferences.
final credentialVaultProvider = Provider<CredentialVault>(
  (ref) => CredentialVault.platform(),
);

/// Provider that manages the list of configured [Instance]s.
final instancesProvider = NotifierProvider<InstancesNotifier, InstancesState>(
  () {
    return InstancesNotifier();
  },
);

/// Provider that returns the currently active Radarr instance.
final currentRadarrInstanceProvider = Provider<Instance?>((ref) {
  return ref.watch(currentInstanceProvider(InstanceType.radarr));
});

/// Provider that returns the currently active Sonarr instance.
final currentSonarrInstanceProvider = Provider<Instance?>((ref) {
  return ref.watch(currentInstanceProvider(InstanceType.sonarr));
});

/// Provider that returns the currently active qBittorrent instance.
final currentQBittorrentInstanceProvider = Provider<Instance?>((ref) {
  return ref.watch(currentInstanceProvider(InstanceType.qbittorrent));
});

/// Provider that returns the currently active Jellyfin instance.
final currentJellyfinInstanceProvider = Provider<Instance?>((ref) {
  return ref.watch(currentInstanceProvider(InstanceType.jellyfin));
});

/// Provider that returns all configured instances of [type].
final instancesByTypeProvider = Provider.family<List<Instance>, InstanceType>((
  ref,
  type,
) {
  final instances = ref.watch(
    instancesProvider.select((state) => state.instances),
  );
  return instances.where((instance) => instance.type == type).toList();
});

/// Provider that returns the selected instance for [type].
final currentInstanceProvider = Provider.family<Instance?, InstanceType>((
  ref,
  type,
) {
  final state = ref.watch(instancesProvider);
  final instances = state.instances.where((instance) => instance.type == type);
  final selectedId = state.selectedInstanceIds[type];

  if (selectedId != null) {
    final selected = instances
        .where((instance) => instance.id == selectedId)
        .firstOrNull;
    if (selected != null) {
      return selected;
    }
  }

  return instances.firstOrNull;
});

/// State for the [InstancesNotifier].
class InstancesState {
  final List<Instance> instances;
  final Map<InstanceType, String> selectedInstanceIds;
  final bool isLoading;

  const InstancesState({
    this.instances = const [],
    this.selectedInstanceIds = const {},
    this.isLoading = true,
  });

  bool get hasRadarr => instances.any((i) => i.type == InstanceType.radarr);
  bool get hasSonarr => instances.any((i) => i.type == InstanceType.sonarr);
  bool get hasJellyfin => instances.any((i) => i.type == InstanceType.jellyfin);
  bool get isEmpty => instances.isEmpty;

  InstancesState copyWith({
    List<Instance>? instances,
    Map<InstanceType, String>? selectedInstanceIds,
    bool? isLoading,
  }) {
    return InstancesState(
      instances: instances ?? this.instances,
      selectedInstanceIds: selectedInstanceIds ?? this.selectedInstanceIds,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

/// Manages the CRUD operations for [Instance]s using SharedPreferences persistence.
class InstancesNotifier extends Notifier<InstancesState> {
  static const _instancesKey = 'instances';
  static const _selectedInstanceKeys = {
    InstanceType.radarr: 'selected_radarr_instance_id',
    InstanceType.sonarr: 'selected_sonarr_instance_id',
    InstanceType.qbittorrent: 'selected_qbittorrent_instance_id',
    InstanceType.jellyfin: 'selected_jellyfin_instance_id',
  };
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  int _resolutionGeneration = 0;
  int _loadGeneration = 0;
  Future<void>? _loadFuture;

  @override
  InstancesState build() {
    logger.debug('[InstancesNotifier] Initializing instances provider');
    ref.onDispose(() {
      _resolutionGeneration++;
      _loadGeneration++;
      _connectivitySubscription?.cancel();
    });
    _loadFuture = _loadInstances();
    return const InstancesState();
  }

  /// Waits until the initial preference read has finished.
  Future<void> _ensureLoaded() => _loadFuture ?? Future<void>.value();

  /// Loads persisted instances from SharedPreferences.
  ///
  /// Each entry is decoded on its own, so one malformed instance does not
  /// drop the rest. Plaintext secrets are encrypted only after the replacement
  /// reads back successfully.
  Future<void> _loadInstances() async {
    final generation = ++_loadGeneration;
    final prefs = await SharedPreferences.getInstance();
    if (generation != _loadGeneration) return;
    final vault = ref.read(credentialVaultProvider);
    final storedInstances = prefs.getString(_instancesKey);
    InstanceLoad loaded;
    try {
      loaded = await vault.load(storedInstances);
    } catch (error, stackTrace) {
      logger.error(
        '[InstancesNotifier] Credential key was not stored; '
        'plaintext secrets were kept',
        error.runtimeType,
        stackTrace,
      );
      loaded = await CredentialVault(
        const PlaintextVaultKeyStore(),
      ).load(storedInstances);
    }
    if (generation != _loadGeneration) return;
    if (loaded.needsCommit) {
      final committed = await vault.commit(
        original: loaded.originalPayload!,
        encrypted: loaded.migratedPayload!,
        write: (key, value) => prefs.setString(key, value),
        read: prefs.getString,
        remove: (key) async {
          await prefs.remove(key);
        },
        instancesKey: _instancesKey,
      );
      if (!committed) {
        logger.warning(
          '[InstancesNotifier] Kept plaintext instance secrets; '
          'encrypted replacement was not verified',
        );
      }
    } else if (prefs.containsKey(instancesMigrationKey)) {
      await prefs.remove(instancesMigrationKey);
    }
    if (generation != _loadGeneration) return;

    final selectedInstanceIds = <InstanceType, String>{};
    for (final entry in _selectedInstanceKeys.entries) {
      final selectedId = prefs.getString(entry.value);
      if (selectedId != null) {
        selectedInstanceIds[entry.key] = selectedId;
      }
    }
    logger.info(
      '[InstancesNotifier] Loaded ${loaded.instances.length} instances',
    );
    state = state.copyWith(
      instances: loaded.instances,
      selectedInstanceIds: selectedInstanceIds,
      isLoading: false,
    );
    _syncConnectionMonitoring();
    _refreshResolvedUrls();
    unawaited(_migrateJellyfinCredentials());
  }

  /// Shows [next] and writes it. Restores the previous list when the vault
  /// refuses the write, so a failure cannot look like a successful save.
  Future<void> _persistState(InstancesState next) async {
    final previous = state;
    state = next;
    try {
      await _saveInstances();
    } catch (error, stackTrace) {
      state = previous;
      logger.error(
        '[InstancesNotifier] Instance list was not saved',
        error.runtimeType,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Persists the current list of instances to SharedPreferences.
  Future<void> _saveInstances() async {
    if (state.isLoading) {
      logger.warning(
        '[InstancesNotifier] Refusing to persist instances while they are still loading',
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final instancesJson = await ref
        .read(credentialVaultProvider)
        .encode(state.instances);
    await prefs.setString(_instancesKey, instancesJson);
  }

  /// Adds a new instance to the list and persists it.
  ///
  /// If notifications are enabled in global settings, it automatically
  /// triggers the auto-configuration for this new instance. Only Radarr and
  /// Sonarr instances are auto-configured: the ntfy webhook setup speaks the
  /// *arr notifications API, and pointing it at another instance type would
  /// send its credentials to a foreign host and always fail.
  Future<void> addInstance(Instance instance) async {
    await _ensureLoaded();
    logger.info(
      '[InstancesNotifier] Adding instance: ${instance.name ?? instance.id}',
    );
    await _persistState(
      state.copyWith(instances: [...state.instances, instance]),
    );
    _syncConnectionMonitoring();

    // Auto-configure notifications if enabled
    final settings = ref.read(settingsProvider);
    if (!settings.notifications.enabled ||
        settings.notifications.ntfyTopic == null) {
      return;
    }

    final isArrInstance =
        instance.type == InstanceType.radarr ||
        instance.type == InstanceType.sonarr;
    if (!isArrInstance) {
      logger.debug(
        '[InstancesNotifier] Skipping notification auto-config for '
        '${instance.type.label} instance: only Radarr/Sonarr support ntfy '
        'webhooks',
      );
      return;
    }

    logger.info(
      '[InstancesNotifier] Auto-configuring notifications for new instance',
    );
    final notificationService = ref.read(remoteNotificationServiceProvider);
    // We run this in background (no await) to not block the UI,
    // but we log failures inside the service.
    notificationService.configureInstance(instance).catchError((e, st) {
      logger.error(
        '[InstancesNotifier] Auto-config failed for new instance',
        e,
        st,
      );
      return NotificationSetupResult.failure(e.toString());
    });
  }

  /// Updates an existing instance in the list.
  Future<void> updateInstance(Instance instance) async {
    await _ensureLoaded();
    final instances = state.instances.map((i) {
      return i.id == instance.id ? instance : i;
    }).toList();
    await _persistState(state.copyWith(instances: instances));
    _syncConnectionMonitoring();
  }

  /// Removes an instance by its ID.
  Future<void> removeInstance(String id) async {
    await _ensureLoaded();
    logger.info('[InstancesNotifier] Removing instance: $id');
    final instances = state.instances.where((i) => i.id != id).toList();
    final selectedInstanceIds = Map<InstanceType, String>.from(
      state.selectedInstanceIds,
    )..removeWhere((_, selectedId) => selectedId == id);
    await _persistState(
      state.copyWith(
        instances: instances,
        selectedInstanceIds: selectedInstanceIds,
      ),
    );
    await _saveSelectedInstances();
    _syncConnectionMonitoring();
  }

  /// Selects the active configured instance for [type].
  Future<void> selectInstance(InstanceType type, String id) async {
    await _ensureLoaded();
    final isConfigured = state.instances.any(
      (instance) => instance.id == id && instance.type == type,
    );
    if (!isConfigured) {
      throw ArgumentError.value(
        id,
        'id',
        'Instance is not configured for type',
      );
    }

    final selectedInstanceIds = Map<InstanceType, String>.from(
      state.selectedInstanceIds,
    )..[type] = id;
    state = state.copyWith(selectedInstanceIds: selectedInstanceIds);
    await _saveSelectedInstances();
  }

  Future<void> _saveSelectedInstances() async {
    final prefs = await SharedPreferences.getInstance();
    for (final entry in _selectedInstanceKeys.entries) {
      final selectedId = state.selectedInstanceIds[entry.key];
      if (selectedId == null) {
        await prefs.remove(entry.value);
      } else {
        await prefs.setString(entry.value, selectedId);
      }
    }
  }

  /// Returns an instance by its ID, or null if not found.
  Instance? getInstanceById(String id) {
    return state.instances.where((i) => i.id == id).firstOrNull;
  }

  /// Validates [instance] and returns it with refreshed server metadata.
  Future<Instance> validateInstance(Instance instance) async {
    logger.debug(
      '[InstancesNotifier] Validating instance data: ${instance.name ?? instance.id}',
    );

    try {
      final resolvedInstance = await ref
          .read(instanceConnectionResolverProvider)
          .resolve(instance);
      final instanceRepo = ref.read(instanceRepositoryProvider);
      final results = await Future.wait<dynamic>([
        instanceRepo.getSystemStatus(resolvedInstance),
        instanceRepo.getTags(resolvedInstance),
      ]);

      final status = results[0] as InstanceStatus;
      final tags = (results[1] as List).cast<Tag>();
      final expectedAppName = resolvedInstance.type.label.toLowerCase();
      final actualAppName = status.appName.trim().toLowerCase();
      if (actualAppName != expectedAppName) {
        throw StateError(
          readAppLocalizations(
            ref,
          ).providerInstanceTypeMismatch(instance.type.label, status.appName),
        );
      }

      return resolvedInstance.copyWith(
        version: status.version,
        name: status.instanceName,
        tags: tags,
      );
    } catch (e, st) {
      logger.error(
        '[InstancesNotifier] Error validating instance: ${instance.name ?? instance.id}',
        e,
        st,
      );
      rethrow;
    }
  }

  /// Validates and persists [instance] as a single transactional operation.
  ///
  /// Jellyfin `username:password` credentials from a Basic `Authorization`
  /// header are first exchanged for a session (see [JellyfinSessionService])
  /// so the password is never persisted; a session created for an instance
  /// that then fails validation is signed out again. A stored session replaced by an API
  /// key is signed out on the server only after the instance is saved.
  ///
  /// The [Instance.ownedApiKey] (and its [Instance.ownedApiKeyDevice])
  /// recorded by the connector setup is kept across edits, since the edit
  /// form does not carry it.
  Future<Instance> validateAndSaveInstance(
    Instance instance, {
    void Function(InstanceSavePhase)? onProgress,
  }) async {
    final stored = getInstanceById(instance.id);
    if (instance.ownedApiKey == null && stored?.ownedApiKey != null) {
      instance = instance.copyWith(
        ownedApiKey: stored!.ownedApiKey,
        ownedApiKeyDevice: stored.ownedApiKeyDevice,
      );
    }
    if (instance.type == InstanceType.jellyfin) {
      onProgress?.call(InstanceSavePhase.preparingCredentials);
    }
    final prepared = await _prepareCredentials(instance);
    final Instance validatedInstance;
    try {
      onProgress?.call(InstanceSavePhase.validating);
      validatedInstance = await validateInstance(prepared);
    } catch (_) {
      final session = prepared.userSession;
      if (session != null && session != instance.userSession) {
        unawaited(
          ref.read(jellyfinSessionServiceProvider).logoutQuietly(prepared),
        );
      }
      rethrow;
    }
    onProgress?.call(InstanceSavePhase.saving);
    final isEditing = state.instances.any(
      (existing) => existing.id == validatedInstance.id,
    );

    if (isEditing) {
      await updateInstance(validatedInstance);
      final replaced = stored?.userSession;
      if (replaced != null && validatedInstance.userSession == null) {
        unawaited(
          ref.read(jellyfinSessionServiceProvider).logoutQuietly(stored!),
        );
      }
    } else {
      await addInstance(validatedInstance);
    }
    ref
        .read(jellyfinSessionExpiredProvider.notifier)
        .clear(validatedInstance.id);

    return validatedInstance;
  }

  /// Exchanges Jellyfin login credentials in [instance] for a session,
  /// signing in against the reachable URL.
  Future<Instance> _prepareCredentials(Instance instance) async {
    if (instance.type != InstanceType.jellyfin) return instance;
    final sessions = ref.read(jellyfinSessionServiceProvider);
    final resolved = await ref
        .read(instanceConnectionResolverProvider)
        .resolve(instance);
    return sessions.exchangeCredentials(resolved);
  }

  /// Migrates Jellyfin instances saved with a password to stored sessions.
  ///
  /// Runs in the background after loading. An instance that cannot sign in
  /// right now (offline, wrong password) keeps working with its credentials
  /// and is retried on the next load; one edited meanwhile is left alone.
  Future<void> _migrateJellyfinCredentials() async {
    final sessions = ref.read(jellyfinSessionServiceProvider);
    final pending = state.instances
        .where(sessions.needsCredentialExchange)
        .toList();
    for (final instance in pending) {
      try {
        final migrated = await _prepareCredentials(instance);
        final current = getInstanceById(instance.id);
        if (current == null ||
            current.apiKey != instance.apiKey ||
            !listEquals(current.headers, instance.headers)) {
          unawaited(sessions.logoutQuietly(migrated));
          continue;
        }
        await updateInstance(
          current.copyWith(
            apiKey: migrated.apiKey,
            headers: migrated.headers,
            userSession: migrated.userSession,
            clearUserSession: migrated.userSession == null,
          ),
        );
        logger.info(
          '[InstancesNotifier] Migrated Jellyfin instance ${instance.id} '
          'from a stored password to a session',
        );
      } catch (e, stackTrace) {
        logger.warning(
          '[InstancesNotifier] Jellyfin credential migration failed for '
          '${instance.id}; retrying on the next load',
          e,
          stackTrace,
        );
      }
    }
  }

  void _syncConnectionMonitoring() {
    final hasAlternativeUrl = state.instances.any(
      (instance) => instance.alternativeUrl?.trim().isNotEmpty ?? false,
    );
    if (!hasAlternativeUrl) {
      _connectivitySubscription?.cancel();
      _connectivitySubscription = null;
      return;
    }
    if (_connectivitySubscription != null) {
      return;
    }

    _connectivitySubscription = ref
        .read(instanceConnectionResolverProvider)
        .connectivityChanges
        .listen(
          (_) => _refreshResolvedUrls(),
          onError: (Object error, StackTrace stackTrace) {
            logger.error(
              '[InstancesNotifier] Connectivity monitoring failed',
              error,
              stackTrace,
            );
          },
        );
  }

  Future<void> _refreshResolvedUrls() async {
    final generation = ++_resolutionGeneration;
    final resolver = ref.read(instanceConnectionResolverProvider);
    final candidates = state.instances
        .where(
          (instance) => instance.alternativeUrl?.trim().isNotEmpty ?? false,
        )
        .toList();

    final resolutions = await Future.wait<MapEntry<Instance, Instance?>>(
      candidates.map((candidate) async {
        try {
          final resolved = await resolver.resolve(candidate);
          return MapEntry<Instance, Instance?>(candidate, resolved);
        } catch (error, stackTrace) {
          logger.warning(
            '[InstancesNotifier] No reachable URL for instance ${candidate.id}',
            error,
            stackTrace,
          );
          return MapEntry<Instance, Instance?>(candidate, null);
        }
      }),
    );
    if (generation != _resolutionGeneration) {
      return;
    }

    final previous = state.instances;
    var instances = previous;
    for (final resolution in resolutions) {
      final candidate = resolution.key;
      final resolved = resolution.value;
      if (resolved == null) {
        continue;
      }
      instances = instances.map((current) {
        if (current.id != candidate.id ||
            current.url != candidate.url ||
            current.alternativeUrl != candidate.alternativeUrl) {
          return current;
        }
        return current.copyWith(activeUrl: resolved.activeUrl);
      }).toList();
    }
    // Publishing an unchanged resolution is not free: the value is a new list,
    // so every listener is notified, and the ones that fetch — the queue above
    // all — rebuild and hit the server again. Only a URL that actually moved is
    // worth waking them for.
    if (_sameInstances(instances, previous)) {
      return;
    }
    state = state.copyWith(instances: instances);
  }

  /// Whether the resolution left every instance exactly as it was.
  bool _sameInstances(List<Instance> resolved, List<Instance> previous) {
    if (resolved.length != previous.length) return false;
    for (var i = 0; i < resolved.length; i++) {
      if (resolved[i] != previous[i]) return false;
    }
    return true;
  }
}
