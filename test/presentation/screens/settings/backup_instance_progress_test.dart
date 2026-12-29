import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:arrmate/core/services/backup_file_service.dart';
import 'package:arrmate/core/services/backup_service.dart';
import 'package:arrmate/core/services/google_auth.dart';
import 'package:arrmate/core/services/google_drive_service.dart';
import 'package:arrmate/core/services/google_oauth_service.dart';
import 'package:arrmate/core/services/jellyfin_connect_setup_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/backup_provider.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/settings/backup_screen.dart';
import 'package:arrmate/presentation/screens/settings/instance_edit_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/localized_app.dart';

class _Backup extends Mock implements BackupService {}

class _Drive extends Mock implements GoogleDriveService {}

class _File extends Mock implements BackupFileService {}

class _OAuth extends Mock implements GoogleOAuthService {}

final _payload = BackupPayload(
  schema: 1,
  appVersion: '1',
  platform: 'linux',
  createdAt: DateTime.utc(2026),
  preferences: const {},
);

class _InstanceFake extends InstancesNotifier {
  _InstanceFake(this.instance);
  final Instance instance;
  final checking = Completer<Instance>();
  final saving = Completer<Instance>();
  final removing = Completer<void>();
  @override
  InstancesState build() =>
      InstancesState(instances: [instance], isLoading: false);
  @override
  Future<Instance> validateInstance(Instance instance) => checking.future;
  @override
  Future<Instance> validateAndSaveInstance(
    Instance value, {
    void Function(InstanceSavePhase)? onProgress,
  }) async {
    onProgress?.call(InstanceSavePhase.validating);
    await checking.future;
    onProgress?.call(InstanceSavePhase.saving);
    return saving.future;
  }

  @override
  Future<void> removeInstance(String id) => removing.future;
}

class _Cleanup extends Mock implements JellyfinConnectSetupService {
  final connectors = Completer<void>();
  final revoke = Completer<void>();
  final logout = Completer<void>();
  @override
  Future<List<String>> disconnect(
    Instance instance, {
    void Function(JellyfinDisconnectPhase)? onProgress,
  }) async {
    onProgress?.call(JellyfinDisconnectPhase.connectors);
    await connectors.future;
    onProgress?.call(JellyfinDisconnectPhase.revokeKey);
    await revoke.future;
    onProgress?.call(JellyfinDisconnectPhase.signOut);
    await logout.future;
    return ['Mock connector cleanup failed'];
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    const fonts = String.fromEnvironment('QA_FONT_DIR');
    if (fonts.isNotEmpty) {
      for (final (family, file) in [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(
              File('$fonts/$file').readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      }
    }
  });

  for (final cloud in [false, true]) {
    testWidgets(
      'backup and restore actual screens use real provider, cloud=$cloud',
      (tester) async {
        final backup = _Backup();
        final drive = _Drive();
        final file = _File();
        final oauth = _OAuth();
        final boundary = GlobalKey();
        final preparing = Completer<BackupPayload>();
        final transfer = Completer<DriveBackupInfo>();
        final fileWrite = Completer<String?>();
        final read = Completer<String?>();
        final download = Completer<String>();
        final restore = Completer<BackupRestoreSummary>();
        when(() => oauth.restoreSession()).thenAnswer(
          (_) async => const GoogleAccount(email: 'mock@example.test'),
        );
        when(() => drive.findBackupFile()).thenAnswer((_) async => null);
        when(() => backup.createPayload()).thenAnswer((_) => preparing.future);
        when(
          () => drive.uploadBackup(_payload.toEncodedJson()),
        ).thenAnswer((_) => transfer.future);
        when(
          () => file.exportBackup(_payload.toEncodedJson()),
        ).thenAnswer((_) => fileWrite.future);
        when(() => file.importBackup()).thenAnswer((_) => read.future);
        when(() => drive.downloadBackup()).thenAnswer((_) => download.future);
        when(
          () => backup.loadBackupPreview(_payload.toEncodedJson()),
        ).thenAnswer((_) async => _payload);
        when(() => backup.restore(_payload)).thenAnswer((_) => restore.future);

        await _pump(tester, boundary, [
          backupConfiguredProvider.overrideWithValue(cloud),
          googleDriveBackupSupportedProvider.overrideWithValue(cloud),
          backupServiceProvider.overrideWithValue(backup),
          googleDriveServiceProvider.overrideWithValue(drive),
          googleOAuthServiceProvider.overrideWithValue(oauth),
          backupFileServiceProvider.overrideWithValue(file),
        ], const BackupScreen());
        final action = find.byKey(
          Key(cloud ? 'backupNowButton' : 'backupExportFileButton'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pump();
        expect(find.text('Preparing backup…'), findsOneWidget);
        preparing.complete(_payload);
        await tester.pump();
        expect(
          find.text(
            cloud
                ? 'Uploading backup to Google Drive…'
                : 'Choose a destination and save backup…',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator),
              )
              .value,
          isNull,
        );
        expect(tester.widget<ListTile>(action).onTap, isNull);
        await _capture(
          tester,
          boundary,
          cloud ? 'drive-upload' : 'local-export',
        );
        if (cloud) {
          transfer.complete(
            DriveBackupInfo(id: 'fake', modifiedTime: _payload.createdAt),
          );
        } else {
          fileWrite.complete('mock.json');
        }
        await tester.pumpAndSettle();

        final preview = find.byKey(
          Key(cloud ? 'backupRestoreButton' : 'backupImportFileButton'),
        );
        await tester.ensureVisible(preview);
        await tester.tap(preview);
        await tester.pump();
        expect(
          find.text(
            cloud
                ? 'Downloading backup from Google Drive…'
                : 'Choose a backup file…',
          ),
          findsOneWidget,
        );
        if (cloud) {
          download.complete(_payload.toEncodedJson());
        } else {
          read.complete(_payload.toEncodedJson());
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('backupRestoreConfirmButton')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          find.text('Restoring settings and connections…'),
          findsOneWidget,
        );
        await _capture(
          tester,
          boundary,
          cloud ? 'drive-restore' : 'local-restore',
        );
        restore.complete(
          const BackupRestoreSummary(
            restoredKeys: 2,
            removedKeys: 0,
            instanceCount: 1,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Restored 2 settings and 1 instances.'), findsWidgets);
      },
    );
  }

  testWidgets('test, save, and remove have distinct actual screen phases', (
    tester,
  ) async {
    final instance = Instance(
      id: 'mock',
      label: 'Mock server',
      url: 'https://example.test',
      apiKey: 'mock-key',
      type: InstanceType.jellyfin,
    );
    final notifier = _InstanceFake(instance);
    final cleanup = _Cleanup();
    final boundary = GlobalKey();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Home')),
        ),
        GoRoute(
          path: '/edit',
          builder: (_, _) => InstanceEditScreen(instanceId: instance.id),
        ),
      ],
    );
    addTearDown(router.dispose);
    await _pump(
      tester,
      boundary,
      [
        instancesProvider.overrideWith(() => notifier),
        jellyfinConnectSetupServiceProvider.overrideWithValue(cleanup),
      ],
      const SizedBox(),
      router: router,
    );
    router.push('/edit');
    await tester.pumpAndSettle();
    final test = find.widgetWithText(OutlinedButton, 'Test Connection');
    await tester.ensureVisible(test);
    await tester.tap(test);
    await tester.pump();
    expect(find.text('Validating server and metadata…'), findsOneWidget);
    await _capture(tester, boundary, 'instance-test');
    notifier.checking.complete(instance.copyWith(name: 'Mock', version: '1'));
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save Instance');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(find.text('Saving instance on this device…'), findsOneWidget);
    await _capture(tester, boundary, 'instance-save');
    notifier.saving.complete(instance);
    await tester.pumpAndSettle();
    router.push('/edit');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.text('Removing this device’s Jellyfin connectors…'),
      findsOneWidget,
    );
    await _capture(tester, boundary, 'instance-remove');
    cleanup.connectors.complete();
    await tester.pump();
    expect(
      find.text('Checking ownership and revoking API key…'),
      findsOneWidget,
    );
    cleanup.revoke.complete();
    await tester.pump();
    expect(find.text('Checking and signing out of Jellyfin…'), findsOneWidget);
    cleanup.logout.complete();
    await tester.pump();
    expect(find.text('Removing instance on this device…'), findsOneWidget);
    notifier.removing.complete();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Mock connector cleanup failed'),
      findsOneWidget,
    );
  });
}

Future<void> _pump(
  WidgetTester tester,
  GlobalKey boundary,
  List<Override> overrides,
  Widget home, {
  GoRouter? router,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(440, 960);
  addTearDown(tester.view.reset);
  final theme = ThemeData(
    fontFamily: const String.fromEnvironment('QA_FONT_DIR').isEmpty
        ? null
        : 'Roboto',
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: RepaintBoundary(
        key: boundary,
        child: router == null
            ? MaterialApp(
                home: home,
                theme: theme,
                debugShowCheckedModeBanner: false,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
              )
            : MaterialApp.router(
                routerConfig: router,
                theme: theme,
                debugShowCheckedModeBanner: false,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  const dir = String.fromEnvironment('QA_EVIDENCE_DIR');
  if (dir.isEmpty) return;
  final bytes = await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  File('$dir/$name.png').writeAsBytesSync(bytes!);
}
