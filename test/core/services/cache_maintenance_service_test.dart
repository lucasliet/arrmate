import 'dart:io';
import 'dart:typed_data';

import 'package:arrmate/core/network/custom_cache_manager.dart';
import 'package:arrmate/core/services/cache_maintenance_service.dart';
import 'package:arrmate/presentation/providers/cache_maintenance_provider.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockCacheManager extends Mock implements CacheManager {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The native cache opens its metadata repository and resolves the temporary
  // cache directory asynchronously. Provide isolated paths before any service
  // is constructed, and keep the handler alive until the cache has closed.
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temporaryDirectory;

  setUpAll(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'arrmate-cache-test-',
    );
    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getTemporaryDirectory' ||
          call.method == 'getApplicationSupportDirectory') {
        return temporaryDirectory.path;
      }
      // Logging is tested separately; do not start background disk logging in
      // this fixture.
      return null;
    });
  });

  tearDownAll(() async {
    messenger.setMockMethodCallHandler(pathProvider, null);
    await temporaryDirectory.delete(recursive: true);
  });

  group('CacheMaintenanceService', () {
    test(
      'should clear the disk cache and record the last cleared timestamp',
      () async {
        // Given
        final cacheManager = MockCacheManager();
        when(cacheManager.emptyCache).thenAnswer((_) async {});
        final clearedAt = DateTime.utc(2026, 3, 4, 5, 6);
        final service = CacheMaintenanceService(
          cacheManager: cacheManager,
          clock: () => clearedAt,
        );

        // When
        await service.clearImageCache();

        // Then
        verify(cacheManager.emptyCache).called(1);
        expect(service.lastClearedAt, clearedAt);
      },
    );

    test(
      'should keep clearing the in-memory cache even when disk clear fails',
      () async {
        // Given
        final cacheManager = MockCacheManager();
        when(cacheManager.emptyCache).thenThrow(Exception('disk unavailable'));
        final clearedAt = DateTime.utc(2026, 3, 4, 5, 6);
        final service = CacheMaintenanceService(
          cacheManager: cacheManager,
          clock: () => clearedAt,
        );

        // When
        await service.clearImageCache();

        // Then
        expect(service.lastClearedAt, clearedAt);
        verify(cacheManager.emptyCache).called(1);
      },
    );
  });

  group('cacheMaintenanceProvider', () {
    test('should clear a file through the default cache manager', () async {
      // Given
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final manager = CustomCacheManager.instance;
      addTearDown(manager.dispose);
      const key = 'https://example.invalid/cached-image';
      final file = await manager.putFile(key, Uint8List.fromList([1, 2, 3]));
      expect(await file.exists(), isTrue);
      expect(await manager.getFileFromCache(key), isNotNull);

      // When
      final service = container.read(cacheMaintenanceProvider);
      await service.clearImageCache();

      // Then
      expect(service, isA<CacheMaintenanceService>());
      expect(service.lastClearedAt, isNotNull);
      expect(await file.exists(), isFalse);
      expect(await manager.getFileFromCache(key), isNull);
    });
  });
}
