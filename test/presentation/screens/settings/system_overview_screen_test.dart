import 'dart:async';

import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instance_storage_provider.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/settings/system_overview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../helpers/localized_app.dart';

void main() {
  testWidgets(
    'should show partial instance data and explicit section failures',
    (tester) async {
      // Given
      final overview = InstanceStorageOverview(
        instance: Instance(
          id: 'radarr-home',
          type: InstanceType.radarr,
          label: 'Home Radarr',
          url: 'https://radarr.example.com',
          apiKey: 'key',
        ),
        status: const InstanceStatus(
          appName: 'Radarr',
          instanceName: 'Home',
          version: '5.0.0',
        ),
        library: const InstanceLibraryStatistics(
          movieCount: 2,
          sizeOnDisk: 4000,
        ),
        diskSpaces: const [
          InstanceDiskSpace(
            path: '/mnt/media',
            label: 'Media',
            freeSpace: 400,
            totalSpace: 1000,
          ),
        ],
        failures: const [
          InstanceOverviewFailure(
            section: InstanceOverviewSection.library,
            message: 'Some library data is unavailable.',
          ),
        ],
      );

      // When
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instancesByTypeProvider.overrideWith(
              (ref, type) =>
                  type == InstanceType.radarr ? [overview.instance] : [],
            ),
            instanceOverviewProgressProvider.overrideWith(
              (ref, instance) => InstanceOverviewProgress(overview, const {}),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: SystemOverviewScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Then
      expect(find.text('System Overview'), findsOneWidget);
      expect(find.text('Home Radarr'), findsOneWidget);
      expect(find.text('v5.0.0'), findsOneWidget);
      expect(find.text('2 Movies'), findsOneWidget);
      expect(find.text('3.9 KB Library'), findsOneWidget);
      expect(find.text('Disk Space'), findsOneWidget);
      expect(find.text('Media'), findsOneWidget);
      expect(find.text('Used 600 B (60%)'), findsOneWidget);
      expect(find.text('400 B free of 1000 B'), findsOneWidget);
      expect(find.text('Some library data is unavailable.'), findsOneWidget);
    },
  );

  testWidgets(
    'pull refresh waits for a slow section while other sections update',
    (tester) async {
      final instance = Instance(
        id: 'home',
        type: InstanceType.radarr,
        label: 'Home Radarr',
        url: 'https://radarr.example.com',
        apiKey: 'fake',
      );
      final slow =
          Completer<InstanceOverviewSectionResult<List<InstanceDiskSpace>>>();
      var statusLoads = 0;
      var libraryLoads = 0;
      var diskLoads = 0;
      Future<void> build() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              instancesByTypeProvider.overrideWith(
                (_, type) => type == InstanceType.radarr ? [instance] : [],
              ),
              instanceStatusSectionProvider.overrideWith((_, instance) async {
                statusLoads++;
                return InstanceOverviewSectionResult(
                  value: InstanceStatus(
                    appName: 'Radarr',
                    instanceName: 'Home',
                    version: statusLoads == 1 ? '5.0.0' : '5.1.0',
                  ),
                );
              }),
              instanceLibrarySectionProvider.overrideWith((_, instance) async {
                libraryLoads++;
                return InstanceOverviewSectionResult(
                  value: InstanceLibraryStatistics(movieCount: libraryLoads),
                );
              }),
              instanceDiskSectionProvider.overrideWith((_, instance) {
                diskLoads++;
                if (diskLoads == 1) {
                  return Future.value(
                    const InstanceOverviewSectionResult(value: []),
                  );
                }
                return slow.future;
              }),
            ],
            child: const MaterialApp(
              localizationsDelegates: testLocalizationsDelegates,
              supportedLocales: testSupportedLocales,
              locale: testLocale,
              home: SystemOverviewScreen(),
            ),
          ),
        );
      }

      await build();
      await tester.pumpAndSettle();
      expect(find.text('v5.0.0'), findsOneWidget);

      final indicator = tester.state<RefreshIndicatorState>(
        find.byType(RefreshIndicator),
      );
      var finished = false;
      final refresh = indicator.show().then((_) => finished = true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // Multiple frames elapse, so a non-observed aggregate would be disposed.
      await tester.pump(const Duration(seconds: 2));
      expect(finished, isFalse);
      expect(find.text('v5.1.0'), findsOneWidget);
      expect(find.text('2 Movies'), findsOneWidget);
      expect(find.text('Loading...'), findsOneWidget);
      expect([statusLoads, libraryLoads, diskLoads], [2, 2, 2]);
      expect(tester.takeException(), isNull);

      slow.complete(const InstanceOverviewSectionResult(value: []));
      await tester.pumpAndSettle();
      await refresh;
      expect(finished, isTrue);
      expect(find.text('Loading...'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('should show an empty state without Arr instances', (
    tester,
  ) async {
    // Given
    final overrides = [instancesByTypeProvider.overrideWith((ref, type) => [])];

    // When
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: SystemOverviewScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Then
    expect(find.text('No Arr instances configured'), findsOneWidget);
  });
}
