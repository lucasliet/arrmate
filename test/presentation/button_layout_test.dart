import 'dart:io';

import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/core/services/update_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/models/settings/notification_settings.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/providers/settings_provider.dart';
import 'package:arrmate/presentation/providers/update_provider.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_details_sheet.dart';
import 'package:arrmate/presentation/screens/settings/instance_edit_screen.dart';
import 'package:arrmate/presentation/screens/player/media_player_screen.dart';
import 'package:arrmate/presentation/screens/player/playback_request.dart';
import 'package:arrmate/presentation/screens/settings/notification_settings_screen.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/widgets/root_mapping_dialog.dart';
import 'package:arrmate/presentation/shared/widgets/seeding_warning_dialog.dart';
import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:arrmate/presentation/widgets/app_alert_dialog.dart';
import 'package:arrmate/presentation/widgets/update_dialog.dart';
import 'package:arrmate/presentation/widgets/whats_new_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/button_layout.dart';
import '../helpers/localized_app.dart';
import 'screens/player/playback_session_controller_test.dart'
    show FakeStreamPlayer;

final _jellyfin = Instance(
  id: 'jellyfin',
  label: 'Jellyfin',
  type: InstanceType.jellyfin,
  url: 'https://jellyfin.invalid',
  apiKey: 'fixture',
);

final _radarr = Instance(
  id: 'radarr',
  label: 'Radarr',
  type: InstanceType.radarr,
  url: 'https://radarr.invalid',
  apiKey: 'fixture',
);

final _torrent = Torrent.fromJson({
  'hash': 'hash',
  'name': 'Example torrent',
  'save_path': '/downloads',
  'magnet_uri': 'magnet:?xt=urn:btih:hash',
  'progress': 1.0,
});

class _Instances extends InstancesNotifier {
  @override
  InstancesState build() => InstancesState(instances: [_jellyfin]);
}

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(
    notifications: NotificationSettings(enabled: true, ntfyTopic: 'topic'),
  );
}

class _Update extends UpdateNotifier {
  @override
  UpdateState build() => UpdateState(
    status: UpdateStatus.available,
    info: AppUpdateInfo(
      version: '9.9.9',
      changelog: 'Changes',
      downloadUrl: 'https://example.invalid',
      publishedAt: DateTime(2026),
    ),
  );
}

Widget _dialog(void Function(BuildContext context) open) => Builder(
  builder: (context) => Center(
    child: GestureDetector(
      onTap: () => open(context),
      child: const Text('Open dialog'),
    ),
  ),
);

final _surfaces = <String, Widget>{
  'add instance': const InstanceEditScreen(),
  'edit Jellyfin instance': InstanceEditScreen(instanceId: _jellyfin.id),
  'notification settings': const NotificationSettingsScreen(),
  'torrent details': TorrentDetailsSheet(torrent: _torrent),
  'update': const UpdateDialog(),
  'whats new': WhatsNewDialog(
    release: AppReleaseInfo(
      version: '9.9.9',
      changelog: 'Changes',
      publishedAt: DateTime(2026),
      isCurrentVersion: true,
    ),
  ),
  'seeding warning': _dialog(
    (context) => showSeedingWarningDialog(
      context: context,
      belowThreshold: [_torrent],
      minimumSeedingDays: 7,
    ),
  ),
  'single seeding warning': _dialog(
    (context) => showSingleTorrentSeedingWarning(
      context: context,
      torrent: _torrent,
      minimumSeedingDays: 7,
    ),
  ),
  'cross seed confirmation': _dialog(
    (context) =>
        showCrossSeedConfirmationDialog(context: context, torrent: _torrent),
  ),
  'Jellyfin folder mapping': _dialog(
    (context) =>
        editJellyfinRootMapping(context, _jellyfin, _radarr, '/movies'),
  ),
  'playback error': MediaPlayerScreen(
    request: PlaybackRequest(
      title: 'Example',
      streamUrl: Uri.parse('https://jellyfin.invalid/stream'),
    ),
    playerFactory: () => FakeStreamPlayer()..failOpen = true,
  ),
};

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Locale locale = testLocale,
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = const Size(360, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        instancesProvider.overrideWith(_Instances.new),
        settingsProvider.overrideWith(_Settings.new),
        updateProvider.overrideWith(_Update.new),
        platformCapabilitiesProvider.overrideWithValue(
          PlatformCapabilities.forPlatform(
            isWeb: false,
            targetPlatform: TargetPlatform.linux,
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(AppColorScheme.blue),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: locale,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final open = find.text('Open dialog');
  if (open.evaluate().isEmpty) return;
  await tester.tap(open);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadRobotoFont);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final locale in testSupportedLocales) {
    for (final MapEntry(key: name, value: surface) in _surfaces.entries) {
      testWidgets('$name keeps button labels intact at 360 px in $locale', (
        tester,
      ) async {
        await _pump(tester, surface, locale: locale);
        final advanced = find.byType(ExpansionTile);
        if (advanced.evaluate().isNotEmpty) {
          await tester.tap(advanced.first);
          await tester.pumpAndSettle();
        }
        expectIntactButtonLabels();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'the instance type selector is tall enough for its icons and names',
    (tester) async {
      await _pump(tester, const InstanceEditScreen());
      final selector = find.byType(SegmentedButton<InstanceType>);
      final style = tester
          .widget<SegmentedButton<InstanceType>>(selector)
          .style!;
      final bounds = tester.getRect(selector);
      final icon = tester.getRect(
        find.descendant(of: selector, matching: find.byIcon(Icons.movie)),
      );
      final name = tester.getRect(find.text('Radarr'));
      expect(icon.top - bounds.top, greaterThanOrEqualTo(8));
      expect(bounds.bottom - name.bottom, greaterThanOrEqualTo(8));
      expect(
        style.tapTargetSize,
        MaterialTapTargetSize.shrinkWrap,
        reason: 'A padded tap target paints the border over the content',
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  for (final textScale in [1.0, 1.3, 2.0]) {
    testWidgets(
      'the instance type names keep their full size at $textScale x',
      (tester) async {
        await _pump(tester, const InstanceEditScreen(), textScale: textScale);
        for (final name in ['Radarr', 'Sonarr', 'qBittorrent', 'Jellyfin']) {
          final label = find.text(name);
          expect(
            tester.getRect(label).height,
            moreOrLessEquals(tester.getSize(label).height),
            reason: '$name must not shrink to fit',
          );
        }

        await tester.tap(find.text('Jellyfin'));
        await tester.pumpAndSettle();
        final selector = tester.widget<SegmentedButton<InstanceType>>(
          find.byType(SegmentedButton<InstanceType>),
        );
        expect(selector.selected, {InstanceType.jellyfin});
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('AppAlertDialog', () {
    Widget dialog(String primary) => AppAlertDialog(
      title: const Text('Title'),
      actions: [
        TextButton(onPressed: () {}, child: const Text('Close')),
        FilledButton(onPressed: () {}, child: Text(primary)),
      ],
    );

    testWidgets('places the actions side by side when they fit', (
      tester,
    ) async {
      await _pump(tester, dialog('Retry'));
      final close = tester.getRect(find.byType(TextButton));
      final primary = tester.getRect(find.byType(FilledButton));
      expect(close.center.dy, primary.center.dy);
      expect(primary.left - close.right, greaterThanOrEqualTo(8));
    });

    testWidgets(
      'stacks the actions on the right with the main one at the bottom',
      (tester) async {
        await _pump(tester, dialog('Download anyway'), textScale: 2);
        final close = tester.getRect(find.byType(TextButton));
        final primary = tester.getRect(find.byType(FilledButton));
        expect(primary.top - close.bottom, greaterThanOrEqualTo(8));
        expect(close.right, moreOrLessEquals(primary.right));
        expect(tester.takeException(), isNull);
      },
    );
  });

  test('every dialog with more than one action uses AppAlertDialog', () {
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            _hasPlainMultiActionDialog(file.readAsStringSync()))
          file.path,
    ];
    expect(offenders, isEmpty, reason: 'See "Botões" in DESIGN_GUIDELINE.md');
  });
}

bool _hasPlainMultiActionDialog(String source) {
  final button = RegExp(r'\b(Text|Filled|Outlined|Elevated)Button(\.\w+)?\(');
  return RegExp(r'\bAlertDialog\(').allMatches(source).any((match) {
    final call = _balancedCall(source, match.end - 1);
    final actions = call.indexOf('actions:');
    if (actions < 0) return false;
    return button.allMatches(call.substring(actions)).length > 1;
  });
}

String _balancedCall(String source, int start) {
  var depth = 0;
  for (var i = start; i < source.length; i++) {
    if (source[i] == '(') depth++;
    if (source[i] == ')' && --depth == 0) return source.substring(start, i + 1);
  }
  return source.substring(start);
}
