import 'dart:io';

import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/advanced_providers.dart';
import 'package:arrmate/presentation/providers/log_access_provider.dart';
import 'package:arrmate/presentation/providers/network_status_provider.dart';
import 'package:arrmate/presentation/screens/settings/logs_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../helpers/fake_log_access_server.dart';
import '../../../../helpers/localized_app.dart';

void main() {
  late FakeLogAccessServer server;
  String? clipboard;

  setUpAll(_loadRoboto);

  setUp(() {
    server = FakeLogAccessServer();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpLogs(
    WidgetTester tester, {
    Locale locale = testLocale,
    double textScale = 1,
    TargetPlatform platform = TargetPlatform.android,
    bool isWeb = false,
  }) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformCapabilitiesProvider.overrideWithValue(
            PlatformCapabilities.forPlatform(
              isWeb: isWeb,
              targetPlatform: platform,
            ),
          ),
          logAccessServerFactoryProvider.overrideWithValue((_) => server),
          logAccessWakelockProvider.overrideWithValue(
            ({required bool enable}) async {},
          ),
          networkAvailabilityProvider.overrideWith((_) => const Stream.empty()),
          arrLogInstancesProvider.overrideWithValue(const []),
          arrLogLoaderProvider.overrideWithValue(
            ({int page = 1}) async => const LogPage(
              page: 1,
              pageSize: 50,
              totalRecords: 0,
              records: [],
            ),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const LogsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> closeAccess(WidgetTester tester) async {
    await tester.ensureVisible(find.byIcon(Icons.sensors_off));
    await tester.tap(find.byIcon(Icons.sensors_off));
    await tester.pumpAndSettle();
  }

  testWidgets('should open, copy the configuration and close', (tester) async {
    await pumpLogs(tester);
    await tester.tap(find.text('MCP access'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open access'));
    await tester.tap(find.text('Open access'));
    await tester.pumpAndSettle();

    expect(find.text('${FakeLogAccessServer.address}'), findsOneWidget);

    await tester.ensureVisible(find.text('Copy configuration'));
    await tester.tap(find.text('Copy configuration'));
    await tester.pumpAndSettle();

    expect(clipboard, contains('Bearer ${server.token}'));
    expect(find.text('Copied'), findsOneWidget);

    await closeAccess(tester);

    expect(server.endpoint, isNull);
    expect(find.text('Open access'), findsOneWidget);
  });

  testWidgets('should show on the logs screen that the access is open', (
    tester,
  ) async {
    await pumpLogs(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open access'));
    await tester.tap(find.text('Open access'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(180, 5));
    await tester.pumpAndSettle();

    expect(find.textContaining('MCP until'), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await closeAccess(tester);
  });

  testWidgets('should not be offered in the browser', (tester) async {
    await pumpLogs(tester, isWeb: true);

    expect(find.byType(FloatingActionButton), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('pt', 'BR'), Locale('es')]) {
    for (final textScale in const [1.0, 1.3]) {
      testWidgets('should fit 360 px in $locale at ${textScale}x', (
        tester,
      ) async {
        await pumpLogs(tester, locale: locale, textScale: textScale);
        _expectSingleLineLabels(tester);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        _expectSingleLineLabels(tester);
        await tester.ensureVisible(find.byIcon(Icons.sensors));
        await tester.tap(find.byIcon(Icons.sensors));
        await tester.pumpAndSettle();
        _expectSingleLineLabels(tester);

        expect(tester.takeException(), isNull);
        await closeAccess(tester);
      });
    }
  }
}

void _expectSingleLineLabels(WidgetTester tester) {
  final labels = find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is ButtonStyleButton || widget is FloatingActionButton,
    ),
    matching: find.byType(RichText),
  );
  expect(labels, findsWidgets);
  for (final label in tester.renderObjectList<RenderParagraph>(labels)) {
    final lines = label
        .getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: label.text.toPlainText().length,
          ),
        )
        .map((box) => box.top)
        .toSet();
    expect(lines, hasLength(1), reason: label.text.toPlainText());
  }
}

/// Measures labels with the font of the app instead of the square test font.
Future<void> _loadRoboto() async {
  final sdk = Platform.environment['FLUTTER_ROOT'];
  final font = File(
    '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
  await (FontLoader(
    'Roboto',
  )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
}
