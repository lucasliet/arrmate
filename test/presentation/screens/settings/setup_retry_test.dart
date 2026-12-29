import 'dart:async';
import 'package:arrmate/core/services/jellyfin_connect_setup_service.dart';
import 'package:arrmate/core/services/remote_notification_setup_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/models/settings/notification_settings.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/settings_provider.dart';
import 'package:arrmate/presentation/screens/settings/instance_edit_screen.dart';
import 'package:arrmate/presentation/screens/settings/notification_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../helpers/localized_app.dart';
import '../../../helpers/retry_evidence.dart';

class _N extends Mock implements RemoteNotificationService {}

class _J extends Mock implements JellyfinConnectSetupService {}

final _radarr = Instance(
  id: 'a',
  label: 'Fixture Radarr',
  type: InstanceType.radarr,
  url: 'https://radarr.invalid',
  apiKey: 'fixture',
);
final _sonarr = Instance(
  id: 'b',
  label: 'Fixture Sonarr',
  type: InstanceType.sonarr,
  url: 'https://sonarr.invalid',
  alternativeUrl: 'https://sonarr-alt.invalid',
  apiKey: 'fixture',
);
final _jellyfin = Instance(
  id: 'c',
  label: 'Fixture Jellyfin',
  type: InstanceType.jellyfin,
  url: 'https://jellyfin.invalid',
  alternativeUrl: 'https://jellyfin-alt.invalid',
  apiKey: 'fixture',
);

class _Instances extends InstancesNotifier {
  @override
  InstancesState build() =>
      InstancesState(instances: [_radarr, _sonarr, _jellyfin]);
  void replace(Instance instance) {
    state = state.copyWith(
      instances: [
        for (final current in state.instances)
          if (current.id == instance.id) instance else current,
      ],
    );
  }
}

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(
    notifications: NotificationSettings(ntfyTopic: 'fixture-topic'),
  );
  void replace() => state = const SettingsState(
    notifications: NotificationSettings(ntfyTopic: 'changed-topic'),
  );
}

void main() {
  setUpAll(() async {
    await loadRetryEvidenceFonts();
    registerFallbackValue(_radarr);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final jellyfin in [false, true]) {
    for (final scenario in [
      'retry',
      'network-retry',
      'changed-target',
      'changed-settings',
    ]) {
      testWidgets('${jellyfin ? 'Jellyfin' : 'Notification'} setup $scenario', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(600, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final n = _N();
        final j = _J();
        final instances = _Instances();
        final settings = _Settings();
        final calls = <String>[];
        var failure = true;
        final retryGate = Completer<void>();
        Future<NotificationSetupResult> result(Instance instance) async {
          calls.add(instance.id);
          if (instance.id == _sonarr.id && failure) {
            failure = false;
            return NotificationSetupResult.failure('Fixture Sonarr refused');
          }
          if (instance.id == _sonarr.id) {
            if (scenario == 'network-retry') {
              expect(instance.effectiveUrl, _sonarr.alternativeUrl);
            }
            await retryGate.future;
          }
          return NotificationSetupResult.success(
            '${instance.label} configured',
          );
        }

        when(
          () => n.configureInstance(any(), settings: any(named: 'settings')),
        ).thenAnswer((inv) async {
          expect(
            (inv.namedArguments[#settings] as NotificationSettings).ntfyTopic,
            'fixture-topic',
          );
          return result(inv.positionalArguments.first as Instance);
        });
        when(
          () => j.configureForAllArrInstances(
            jellyfinInstance: any(named: 'jellyfinInstance'),
            instances: any(named: 'instances'),
            onProgress: any(named: 'onProgress'),
          ),
        ).thenAnswer((inv) async {
          expect(
            inv.namedArguments[#jellyfinInstance],
            scenario == 'network-retry' && !failure
                ? _jellyfin.copyWith(activeUrl: _jellyfin.alternativeUrl)
                : _jellyfin,
          );
          final targets = inv.namedArguments[#instances] as List<Instance>;
          final callback =
              inv.namedArguments[#onProgress] as void Function(int, bool?);
          final outcomes = <NotificationSetupResult>[];
          for (var index = 0; index < targets.length; index++) {
            callback(index, null);
            final outcome = await result(targets[index]);
            callback(index, outcome.isSuccess);
            outcomes.add(outcome);
          }
          return outcomes;
        });
        await tester.pumpWidget(
          RepaintBoundary(
            key: retryEvidenceCapture,
            child: ProviderScope(
              overrides: [
                instancesProvider.overrideWith(() => instances),
                settingsProvider.overrideWith(() => settings),
                remoteNotificationServiceProvider.overrideWithValue(n),
                jellyfinConnectSetupServiceProvider.overrideWithValue(j),
              ],
              child: MaterialApp(
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
                theme: ThemeData(
                  fontFamily: retryEvidenceDirectory.isNotEmpty
                      ? 'Roboto'
                      : null,
                  colorSchemeSeed: Colors.blueGrey,
                  useMaterial3: true,
                ),
                debugShowCheckedModeBanner: false,
                home: jellyfin
                    ? InstanceEditScreen(instanceId: _jellyfin.id)
                    : const NotificationSettingsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.text(
          jellyfin
              ? 'Set Up Library Auto-Update'
              : 'Auto-configure *arr instances',
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(calls, ['a', 'b']);
        expect(find.text('1 succeeded · 1 failed'), findsOneWidget);
        expect(find.textContaining('Fixture Sonarr refused'), findsOneWidget);
        final prefix = '${jellyfin ? 'jellyfin' : 'notifications'}-$scenario';
        await captureRetryEvidence(tester, '$prefix-partial');
        if (scenario == 'network-retry') {
          instances.replace(
            _sonarr.copyWith(activeUrl: _sonarr.alternativeUrl),
          );
          if (jellyfin) {
            instances.replace(
              _jellyfin.copyWith(activeUrl: _jellyfin.alternativeUrl),
            );
          }
        } else if (scenario == 'changed-target') {
          instances.replace(_sonarr.copyWith(url: 'https://different.invalid'));
        } else if (scenario == 'changed-settings') {
          if (jellyfin) {
            instances.replace(
              _jellyfin.copyWith(url: 'https://different.invalid'),
            );
          } else {
            settings.replace();
          }
        }
        await tester.tap(find.text('Retry failed items'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        if (!['retry', 'network-retry'].contains(scenario)) {
          expect(calls, ['a', 'b']);
          expect(find.textContaining('Nothing was retried.'), findsOneWidget);
          await captureRetryEvidence(tester, '$prefix-blocked');
        } else {
          expect(calls, ['a', 'b', 'b']);
          expect(find.text('1 of 2 processed'), findsOneWidget);
          await captureRetryEvidence(tester, '$prefix-running');
          retryGate.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text('2 succeeded · 0 failed'), findsOneWidget);
          expect(
            find.textContaining('Fixture Sonarr configured'),
            findsOneWidget,
          );
          await captureRetryEvidence(tester, '$prefix-success');
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
        }
      });
    }
  }
}
