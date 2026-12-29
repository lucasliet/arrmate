import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arrmate/core/network/instance_connection_resolver.dart';
import 'package:arrmate/core/security/credential_vault.dart';
import 'package:arrmate/core/security/vault_key_store.dart';
import 'package:arrmate/core/services/jellyfin_session_service.dart';
import 'package:arrmate/data/api/jellyfin_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/instance_repository.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/jellyfin_session_state_provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockInstanceRepository extends Mock implements InstanceRepository {}

class MockJellyfinService extends Mock implements JellyfinService {}

const _jellyfinSession = InstanceUserSession(
  accessToken: 'token-123',
  deviceId: 'arrmate-device-1',
  userId: 'user-9',
  userName: 'admin',
);

/// Basic `Authorization` header carrying [credentials] (Add Basic Auth).
InstanceHeader _basicAuth(String credentials) => InstanceHeader(
  name: 'Authorization',
  value: 'Basic ${base64Encode(utf8.encode(credentials))}',
);

/// Session service whose sign-in always succeeds with [_jellyfinSession]
/// for instances carrying a Basic `username:password` header and no API key,
/// as the real [JellyfinService] resolves its authentication mode.
JellyfinSessionService _signingInSessions() {
  return JellyfinSessionService(
    jellyfinServiceFactory: (instance) {
      final service = MockJellyfinService();
      final hasBasic =
          instance.apiKey.isEmpty &&
          JellyfinService.decodeBasicCredentials(instance.headers) != null;
      when(() => service.hasLoginCredentials).thenReturn(hasBasic);
      when(() => service.signIn()).thenAnswer((_) async => _jellyfinSession);
      when(() => service.logout()).thenAnswer((_) async {});
      return service;
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(Instance());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('stores a Jellyfin session instead of the password on save', () async {
    // Given
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    when(() => repository.getSystemStatus(any())).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Jellyfin',
        instanceName: 'Home Jellyfin',
        version: '12.2.0',
      ),
    );
    when(() => repository.getTags(any())).thenAnswer((_) async => []);
    final instance = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      headers: [_basicAuth('admin:secret-password')],
    );

    // When
    final phases = <InstanceSavePhase>[];
    final saved = await container
        .read(instancesProvider.notifier)
        .validateAndSaveInstance(instance, onProgress: phases.add);
    expect(phases, [
      InstanceSavePhase.preparingCredentials,
      InstanceSavePhase.validating,
      InstanceSavePhase.saving,
    ]);

    // Then
    expect(saved.apiKey, isEmpty);
    expect(saved.userSession, _jellyfinSession);
    final validated =
        verify(() => repository.getSystemStatus(captureAny())).captured.single
            as Instance;
    expect(validated.apiKey, isEmpty);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString('instances'),
      isNot(contains('secret-password')),
    );
  });

  test('does not store a Basic password saved next to an API key', () async {
    // Given
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    when(() => repository.getSystemStatus(any())).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Jellyfin',
        instanceName: 'Home Jellyfin',
        version: '12.2.0',
      ),
    );
    when(() => repository.getTags(any())).thenAnswer((_) async => []);
    final basicAuth = _basicAuth('admin:secret-password');
    final encodedPassword = basicAuth.value.substring('Basic '.length);
    final instance = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      apiKey: 'server-key',
      headers: [basicAuth],
    );

    // When
    final saved = await container
        .read(instancesProvider.notifier)
        .validateAndSaveInstance(instance);

    // Then
    expect(saved.apiKey, 'server-key');
    expect(saved.headers, isEmpty);
    expect(saved.userSession, isNull);
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.getString('instances');
    expect(stored, contains('enc:v1:'));
    expect(stored, isNot(contains('server-key')));
    expect(stored, isNot(contains(encodedPassword)));
  });

  test('keeps the owned Jellyfin API key when an edit is saved', () async {
    // Given
    final paired = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      userSession: _jellyfinSession,
      ownedApiKey: 'owned-key',
      ownedApiKeyDevice: 'a1b2c3d4',
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([paired.toJson()]),
    });
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    when(() => repository.getSystemStatus(any())).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Jellyfin',
        instanceName: 'Home Jellyfin',
        version: '12.2.0',
      ),
    );
    when(() => repository.getTags(any())).thenAnswer((_) async => []);

    // When — the edit form never carries the owned key.
    final saved = await container
        .read(instancesProvider.notifier)
        .validateAndSaveInstance(
          Instance(
            id: 'jellyfin-home',
            type: InstanceType.jellyfin,
            label: 'Renamed',
            url: 'https://jellyfin.example.com',
            userSession: _jellyfinSession,
          ),
        );

    // Then
    expect(saved.label, 'Renamed');
    expect(saved.ownedApiKey, 'owned-key');
    expect(saved.ownedApiKeyDevice, 'a1b2c3d4');
  });

  test('signs out a replaced session only after the key is saved', () async {
    // Given
    final paired = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      userSession: _jellyfinSession,
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([paired.toJson()]),
    });
    final repository = MockInstanceRepository();
    final jellyfin = MockJellyfinService();
    when(() => jellyfin.hasLoginCredentials).thenReturn(false);
    late final ProviderContainer container;
    final sessionsSeenOnLogout = <InstanceUserSession?>[];
    when(() => jellyfin.logout()).thenAnswer((_) async {
      sessionsSeenOnLogout.add(
        container.read(instancesProvider).instances.single.userSession,
      );
    });
    container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(
          JellyfinSessionService(jellyfinServiceFactory: (_) => jellyfin),
        ),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    when(() => repository.getSystemStatus(any())).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Jellyfin',
        instanceName: 'Home Jellyfin',
        version: '12.2.0',
      ),
    );
    when(() => repository.getTags(any())).thenAnswer((_) async => []);

    // When
    final saved = await container
        .read(instancesProvider.notifier)
        .validateAndSaveInstance(
          Instance(
            id: 'jellyfin-home',
            type: InstanceType.jellyfin,
            label: 'Home',
            url: 'https://jellyfin.example.com',
            apiKey: 'server-key',
          ),
        );
    await pumpEventQueue();

    // Then
    expect(saved.apiKey, 'server-key');
    expect(saved.userSession, isNull);
    final stored = container.read(instancesProvider).instances.single;
    expect(stored.apiKey, 'server-key');
    expect(stored.userSession, isNull);
    verify(() => jellyfin.logout()).called(1);
    expect(sessionsSeenOnLogout, [null]);
  });

  test('clears the expired-session flag once a new login is saved', () async {
    // Given
    final stored = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      userSession: _jellyfinSession,
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([stored.toJson()]),
    });
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    container
        .read(jellyfinSessionExpiredProvider.notifier)
        .markExpired('jellyfin-home');
    when(() => repository.getSystemStatus(any())).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Jellyfin',
        instanceName: 'Home Jellyfin',
        version: '12.2.0',
      ),
    );
    when(() => repository.getTags(any())).thenAnswer((_) async => []);

    // When
    await container
        .read(instancesProvider.notifier)
        .validateAndSaveInstance(
          stored.copyWith(
            headers: [_basicAuth('admin:new-password')],
            clearUserSession: true,
          ),
        );

    // Then
    expect(
      container.read(jellyfinSessionExpiredProvider),
      isNot(contains('jellyfin-home')),
    );
    expect(
      container.read(instancesProvider).instances.single.userSession,
      _jellyfinSession,
    );
  });

  test(
    'a new login over a session from another device never signs it out',
    () async {
      // Given
      const restored = InstanceUserSession(
        accessToken: 'restored-token',
        deviceId: 'device-other',
        userId: 'user-9',
        userName: 'admin',
        deviceTag: 'otherdev',
      );
      final stored = Instance(
        id: 'jellyfin-home',
        type: InstanceType.jellyfin,
        label: 'Home',
        url: 'https://jellyfin.example.com',
        userSession: restored,
      );
      SharedPreferences.setMockInitialValues({
        'instances': jsonEncode([stored.toJson()]),
      });
      const signedIn = InstanceUserSession(
        accessToken: 'new-token',
        deviceId: 'device-new',
        userId: 'user-9',
        userName: 'admin',
        deviceTag: 'thisdev',
      );
      final repository = MockInstanceRepository();
      final jellyfin = MockJellyfinService();
      when(() => jellyfin.hasLoginCredentials).thenReturn(false);
      when(() => jellyfin.signIn()).thenAnswer((_) async => signedIn);
      when(() => jellyfin.logout()).thenAnswer((_) async {});
      final container = ProviderContainer(
        overrides: [
          instanceRepositoryProvider.overrideWithValue(repository),
          jellyfinSessionServiceProvider.overrideWithValue(
            JellyfinSessionService(jellyfinServiceFactory: (_) => jellyfin),
          ),
        ],
      );
      addTearDown(container.dispose);
      await _waitUntilLoaded(container);
      when(() => jellyfin.hasLoginCredentials).thenReturn(true);
      when(() => repository.getSystemStatus(any())).thenAnswer(
        (_) async => const InstanceStatus(
          appName: 'Jellyfin',
          instanceName: 'Home Jellyfin',
          version: '12.2.0',
        ),
      );
      when(() => repository.getTags(any())).thenAnswer((_) async => []);

      // When
      final saved = await container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(
            Instance(
              id: 'jellyfin-home',
              type: InstanceType.jellyfin,
              label: 'Home',
              url: 'https://jellyfin.example.com',
              headers: [_basicAuth('admin:pass')],
            ),
          );
      await pumpEventQueue();

      // Then
      expect(saved.apiKey, isEmpty);
      expect(saved.userSession, signedIn);
      final persisted = container.read(instancesProvider).instances.single;
      expect(persisted.userSession, signedIn);
      verifyNever(() => jellyfin.logout());
    },
  );

  test('keeps the stored session when validating the API key fails', () async {
    // Given
    final paired = Instance(
      id: 'jellyfin-home',
      type: InstanceType.jellyfin,
      label: 'Home',
      url: 'https://jellyfin.example.com',
      userSession: _jellyfinSession,
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([paired.toJson()]),
    });
    final repository = MockInstanceRepository();
    final jellyfin = MockJellyfinService();
    when(() => jellyfin.hasLoginCredentials).thenReturn(false);
    when(() => jellyfin.logout()).thenAnswer((_) async {});
    final container = ProviderContainer(
      overrides: [
        instanceRepositoryProvider.overrideWithValue(repository),
        jellyfinSessionServiceProvider.overrideWithValue(
          JellyfinSessionService(jellyfinServiceFactory: (_) => jellyfin),
        ),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    when(
      () => repository.getSystemStatus(any()),
    ).thenAnswer((_) async => throw Exception('server unreachable'));
    when(() => repository.getTags(any())).thenAnswer((_) async => []);

    // When
    await expectLater(
      container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(
            Instance(
              id: 'jellyfin-home',
              type: InstanceType.jellyfin,
              label: 'Home',
              url: 'https://jellyfin.example.com',
              apiKey: 'server-key',
            ),
          ),
      throwsException,
    );
    await pumpEventQueue();

    // Then
    final stored = container.read(instancesProvider).instances.single;
    expect(stored.apiKey, isEmpty);
    expect(stored.userSession, _jellyfinSession);
    verifyNever(() => jellyfin.logout());
  });

  test('migrates a Jellyfin instance saved with a password on load', () async {
    // Given
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([
        Instance(
          id: 'jellyfin-legacy',
          type: InstanceType.jellyfin,
          label: 'Legacy',
          url: 'https://jellyfin.example.com',
          headers: [_basicAuth('admin:secret-password')],
        ).toJson(),
      ]),
    });
    final container = ProviderContainer(
      overrides: [
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);

    // When
    await _waitUntilLoaded(container);
    await _waitUntil(
      () =>
          container.read(instancesProvider).instances.single.userSession !=
          null,
    );

    // Then
    final migrated = container.read(instancesProvider).instances.single;
    expect(migrated.apiKey, isEmpty);
    expect(migrated.userSession, _jellyfinSession);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString('instances'),
      isNot(contains('secret-password')),
    );
  });

  test('drops a Basic password stored next to an API key on load', () async {
    // Given
    final basicAuth = _basicAuth('admin:secret-password');
    final encodedPassword = basicAuth.value.substring('Basic '.length);
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([
        Instance(
          id: 'jellyfin-legacy',
          type: InstanceType.jellyfin,
          label: 'Legacy',
          url: 'https://jellyfin.example.com',
          apiKey: 'server-key',
          headers: [basicAuth],
        ).toJson(),
      ]),
    });
    final container = ProviderContainer(
      overrides: [
        jellyfinSessionServiceProvider.overrideWithValue(_signingInSessions()),
      ],
    );
    addTearDown(container.dispose);

    // When
    await _waitUntilLoaded(container);
    await _waitUntil(
      () => container.read(instancesProvider).instances.single.headers.isEmpty,
    );

    // Then
    final migrated = container.read(instancesProvider).instances.single;
    expect(migrated.apiKey, 'server-key');
    expect(migrated.userSession, isNull);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString('instances'),
      isNot(contains(encodedPassword)),
    );
  });

  test(
    'drops a session stored next to an API key and a Basic password on load',
    () async {
      // Given
      SharedPreferences.setMockInitialValues({
        'instances': jsonEncode([
          Instance(
            id: 'jellyfin-legacy',
            type: InstanceType.jellyfin,
            label: 'Legacy',
            url: 'https://jellyfin.example.com',
            apiKey: 'server-key',
            headers: [_basicAuth('admin:secret-password')],
            userSession: _jellyfinSession,
          ).toJson(),
        ]),
      });
      final container = ProviderContainer(
        overrides: [
          jellyfinSessionServiceProvider.overrideWithValue(
            _signingInSessions(),
          ),
        ],
      );
      addTearDown(container.dispose);

      // When
      await _waitUntilLoaded(container);
      await _waitUntil(
        () =>
            container.read(instancesProvider).instances.single.headers.isEmpty,
      );

      // Then
      final migrated = container.read(instancesProvider).instances.single;
      expect(migrated.apiKey, 'server-key');
      expect(migrated.userSession, isNull);
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getString('instances'),
        isNot(contains(_jellyfinSession.accessToken)),
      );
    },
  );

  test(
    'should persist and restore the selected instance for each type',
    () async {
      final firstContainer = ProviderContainer();
      addTearDown(firstContainer.dispose);
      await _waitUntilLoaded(firstContainer);
      final notifier = firstContainer.read(instancesProvider.notifier);
      final firstRadarr = Instance(
        id: 'radarr-home',
        type: InstanceType.radarr,
        label: 'Home',
        url: 'https://home.example.com',
        apiKey: 'key',
      );
      final secondRadarr = Instance(
        id: 'radarr-remote',
        type: InstanceType.radarr,
        label: 'Remote',
        url: 'https://remote.example.com',
        apiKey: 'key',
      );

      await notifier.addInstance(firstRadarr);
      await notifier.addInstance(secondRadarr);
      await notifier.selectInstance(InstanceType.radarr, secondRadarr.id);

      expect(
        firstContainer.read(currentRadarrInstanceProvider),
        equals(secondRadarr),
      );

      final restoredContainer = ProviderContainer();
      addTearDown(restoredContainer.dispose);
      await _waitUntilLoaded(restoredContainer);

      expect(
        restoredContainer.read(currentRadarrInstanceProvider),
        equals(secondRadarr),
      );
    },
  );

  test('should reject selecting an instance with a different type', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    final notifier = container.read(instancesProvider.notifier);
    final sonarr = Instance(
      id: 'sonarr-home',
      type: InstanceType.sonarr,
      label: 'Home',
      url: 'https://home.example.com',
      apiKey: 'key',
    );
    await notifier.addInstance(sonarr);

    expect(
      () => notifier.selectInstance(InstanceType.radarr, sonarr.id),
      throwsArgumentError,
    );
  });

  test(
    'should not invalidate type instance lists when selection changes',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await _waitUntilLoaded(container);
      final notifier = container.read(instancesProvider.notifier);
      final firstRadarr = Instance(
        id: 'radarr-home',
        type: InstanceType.radarr,
        label: 'Home',
        url: 'https://home.example.com',
        apiKey: 'key',
      );
      final secondRadarr = Instance(
        id: 'radarr-remote',
        type: InstanceType.radarr,
        label: 'Remote',
        url: 'https://remote.example.com',
        apiKey: 'key',
      );
      await notifier.addInstance(firstRadarr);
      await notifier.addInstance(secondRadarr);
      var notifications = 0;
      final subscription = container.listen(
        instancesByTypeProvider(InstanceType.radarr),
        (_, _) => notifications++,
      );
      addTearDown(subscription.close);

      await notifier.selectInstance(InstanceType.radarr, secondRadarr.id);

      expect(notifications, 0);
      expect(container.read(instancesByTypeProvider(InstanceType.radarr)), [
        firstRadarr,
        secondRadarr,
      ]);
    },
  );

  test(
    'should validate matching app name before persisting an instance',
    () async {
      final repository = MockInstanceRepository();
      final container = ProviderContainer(
        overrides: [instanceRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await _waitUntilLoaded(container);
      final instance = Instance(
        id: 'radarr-home',
        type: InstanceType.radarr,
        label: 'Home',
        url: 'https://home.example.com',
        apiKey: 'key',
      );
      when(() => repository.getSystemStatus(instance)).thenAnswer(
        (_) async => const InstanceStatus(
          appName: 'RADARR',
          instanceName: 'Home Radarr',
          version: '5.0.0',
        ),
      );
      when(() => repository.getTags(instance)).thenAnswer((_) async => []);

      final validated = await container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(instance);

      expect(validated.name, 'Home Radarr');
      expect(validated.version, '5.0.0');
      expect(container.read(instancesProvider).instances, [validated]);
      final preferences = await SharedPreferences.getInstance();
      final persisted =
          jsonDecode(preferences.getString('instances')!) as List<dynamic>;
      expect(persisted, hasLength(1));
    },
  );

  test('should not persist an instance with a mismatched app name', () async {
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [instanceRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    final instance = Instance(
      id: 'radarr-home',
      type: InstanceType.radarr,
      label: 'Home',
      url: 'https://home.example.com',
      apiKey: 'key',
    );
    when(() => repository.getSystemStatus(instance)).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Sonarr',
        instanceName: 'Home Sonarr',
        version: '4.0.0',
      ),
    );
    when(() => repository.getTags(instance)).thenAnswer((_) async => []);

    await expectLater(
      container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(instance),
      throwsStateError,
    );

    expect(container.read(instancesProvider).instances, isEmpty);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('instances'), isNull);
  });

  test('should preserve an existing instance when validation fails', () async {
    final repository = MockInstanceRepository();
    final container = ProviderContainer(
      overrides: [instanceRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    final notifier = container.read(instancesProvider.notifier);
    final original = Instance(
      id: 'radarr-home',
      type: InstanceType.radarr,
      label: 'Home',
      url: 'https://home.example.com',
      apiKey: 'key',
    );
    final invalidUpdate = original.copyWith(url: 'https://invalid.example.com');
    await notifier.addInstance(original);
    when(() => repository.getSystemStatus(invalidUpdate)).thenAnswer(
      (_) async => const InstanceStatus(
        appName: 'Sonarr',
        instanceName: 'Wrong Server',
        version: '4.0.0',
      ),
    );
    when(() => repository.getTags(invalidUpdate)).thenAnswer((_) async => []);

    await expectLater(
      notifier.validateAndSaveInstance(invalidUpdate),
      throwsStateError,
    );

    expect(container.read(instancesProvider).instances, [original]);
    final preferences = await SharedPreferences.getInstance();
    final persisted =
        jsonDecode(preferences.getString('instances')!) as List<dynamic>;
    expect((persisted.single as Map<String, dynamic>)['url'], original.url);
  });

  test(
    'should validate and save using the URL selected for the network',
    () async {
      final repository = MockInstanceRepository();
      final resolver = InstanceConnectionResolver(
        loadConnectivity: () async => [ConnectivityResult.mobile],
        ping: (instance, uri) async => true,
        connectivityChanges: const Stream.empty(),
      );
      final container = ProviderContainer(
        overrides: [
          instanceRepositoryProvider.overrideWithValue(repository),
          instanceConnectionResolverProvider.overrideWithValue(resolver),
        ],
      );
      addTearDown(container.dispose);
      await _waitUntilLoaded(container);
      final instance = Instance(
        id: 'radarr-home',
        type: InstanceType.radarr,
        label: 'Home',
        url: 'http://192.168.1.10:7878',
        alternativeUrl: 'https://radarr.example.com',
        apiKey: 'key',
      );
      final resolvedInstance = instance.copyWith(
        activeUrl: 'https://radarr.example.com',
      );
      when(() => repository.getSystemStatus(resolvedInstance)).thenAnswer(
        (_) async => const InstanceStatus(
          appName: 'Radarr',
          instanceName: 'Home Radarr',
          version: '5.0.0',
        ),
      );
      when(
        () => repository.getTags(resolvedInstance),
      ).thenAnswer((_) async => []);

      final validated = await container
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(instance);

      expect(validated.effectiveUrl, 'https://radarr.example.com');
      expect(
        container.read(currentRadarrInstanceProvider)?.effectiveUrl,
        'https://radarr.example.com',
      );
    },
  );

  test('should ignore a URL resolution from an older network', () async {
    final instance = Instance(
      id: 'radarr-home',
      type: InstanceType.radarr,
      label: 'Home',
      url: 'http://192.168.1.10:7878',
      alternativeUrl: 'https://radarr.example.com',
      apiKey: 'key',
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([instance.toJson()]),
    });
    final connectivityChanges =
        StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivityChanges.close);
    final firstProbe = Completer<bool>();
    final secondProbe = Completer<bool>();
    var connectivityLoads = 0;
    var probeCalls = 0;
    final resolver = InstanceConnectionResolver(
      loadConnectivity: () async {
        connectivityLoads++;
        return connectivityLoads == 1
            ? [ConnectivityResult.wifi]
            : [ConnectivityResult.mobile];
      },
      ping: (instance, uri) {
        probeCalls++;
        return probeCalls == 1 ? firstProbe.future : secondProbe.future;
      },
      connectivityChanges: connectivityChanges.stream,
    );
    final container = ProviderContainer(
      overrides: [
        instanceConnectionResolverProvider.overrideWithValue(resolver),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    await _waitUntil(() => probeCalls == 1);

    connectivityChanges.add([ConnectivityResult.mobile]);
    await _waitUntil(() => probeCalls == 2);
    secondProbe.complete(true);
    await _waitUntil(
      () =>
          container.read(currentRadarrInstanceProvider)?.effectiveUrl ==
          instance.alternativeUrl,
    );
    firstProbe.complete(true);
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(currentRadarrInstanceProvider)?.effectiveUrl,
      instance.alternativeUrl,
    );
  });

  test('should not republish a resolution that changed nothing', () async {
    // Given
    // Every listener of the instances is woken by a new state, and the ones
    // that fetch — the queue among them — go back to the server for it. Only
    // instances configured with a second URL are ever re-resolved, so a
    // needless publish costs exactly the setups that have one.
    final instance = Instance(
      id: 'radarr-home',
      type: InstanceType.radarr,
      label: 'Home',
      url: 'http://192.168.1.10:7878',
      alternativeUrl: 'https://radarr.example.com',
      apiKey: 'key',
    );
    SharedPreferences.setMockInitialValues({
      'instances': jsonEncode([instance.toJson()]),
    });
    final connectivityChanges =
        StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivityChanges.close);
    var probeCalls = 0;
    final resolver = InstanceConnectionResolver(
      loadConnectivity: () async => [ConnectivityResult.wifi],
      ping: (instance, uri) async {
        probeCalls++;
        return true;
      },
      connectivityChanges: connectivityChanges.stream,
    );
    final container = ProviderContainer(
      overrides: [
        instanceConnectionResolverProvider.overrideWithValue(resolver),
      ],
    );
    addTearDown(container.dispose);
    await _waitUntilLoaded(container);
    await _waitUntil(() => probeCalls >= 1);

    var notifications = 0;
    container.listen(instancesProvider, (_, _) => notifications++);

    // When the network reports a change that resolves to the very same URLs
    connectivityChanges.add([ConnectivityResult.mobile]);
    await _waitUntil(() => probeCalls >= 2);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    // Then
    expect(notifications, 0);
  });

  test(
    'keeps plaintext preferences when the vault key cannot be stored',
    () async {
      final original = jsonEncode([
        Instance(
          id: 'radarr-home',
          type: InstanceType.radarr,
          label: 'Home',
          url: 'http://radarr.local',
          apiKey: 'server-key-value',
        ).toJson(),
      ]);
      SharedPreferences.setMockInitialValues({'instances': original});
      final container = ProviderContainer(
        overrides: [
          credentialVaultProvider.overrideWithValue(
            CredentialVault(_RejectingVaultKeyStore()),
          ),
        ],
      );
      addTearDown(container.dispose);

      await _waitUntilLoaded(container);

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('instances'), original);
      expect(preferences.containsKey(instancesMigrationKey), isFalse);
      final loaded = container.read(instancesProvider);
      expect(loaded.isLoading, isFalse);
      expect(loaded.instances.single.apiKey, 'server-key-value');
      expect(loaded.instances.single.credentialsUnreadable, isFalse);
    },
  );

  test('keeps stored instances when the vault key cannot be read', () async {
    final key = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final sealed =
        await CredentialVault(
          MemoryVaultKeyStore(key: Uint8List.fromList(key)),
        ).encode([
          Instance(
            id: 'radarr-home',
            type: InstanceType.radarr,
            label: 'Home',
            url: 'http://radarr.local',
            apiKey: 'server-key-value',
          ),
        ]);
    SharedPreferences.setMockInitialValues({'instances': sealed});
    final store = _ThrowingReadVault();
    final container = ProviderContainer(
      overrides: [
        credentialVaultProvider.overrideWithValue(CredentialVault(store)),
      ],
    );
    addTearDown(container.dispose);

    await _waitUntilLoaded(container);

    final loaded = container.read(instancesProvider);
    expect(loaded.isLoading, isFalse);
    expect(loaded.instances, hasLength(1));
    expect(loaded.instances.single.label, 'Home');
    expect(loaded.instances.single.credentialsUnreadable, isTrue);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('instances'), sealed);
    expect(store.writes, 0);

    await expectLater(
      container
          .read(instancesProvider.notifier)
          .addInstance(
            Instance(
              id: 'sonarr-home',
              type: InstanceType.sonarr,
              label: 'Shows',
              url: 'http://sonarr.local',
              apiKey: 'sonarr-key',
            ),
          ),
      throwsA(isA<VaultKeyUnavailable>()),
    );

    expect(container.read(instancesProvider).instances, hasLength(1));
    expect(preferences.getString('instances'), sealed);
    expect(store.writes, 0);
  });
}

class _ThrowingReadVault implements VaultKeyStore {
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => throw StateError('keystore');

  @override
  Future<void> write(Uint8List key) async {
    writes++;
  }

  @override
  Future<void> delete() async {}
}

class _RejectingVaultKeyStore implements VaultKeyStore {
  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) async {
    throw StateError('Credential vault key was not stored');
  }

  @override
  Future<void> delete() async {}
}

Future<void> _waitUntilLoaded(ProviderContainer container) async {
  container.read(instancesProvider);
  while (container.read(instancesProvider).isLoading) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Condition was not met before the timeout');
    }
    await Future<void>.delayed(Duration.zero);
  }
}
