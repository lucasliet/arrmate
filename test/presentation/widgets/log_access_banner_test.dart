import 'package:arrmate/presentation/providers/log_access_provider.dart';
import 'package:arrmate/presentation/providers/network_status_provider.dart';
import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/presentation/router/app_router.dart';
import 'package:arrmate/presentation/screens/notifications/notifications_screen.dart';
import 'package:arrmate/presentation/screens/player/media_player_screen.dart';
import 'package:arrmate/presentation/screens/player/playback_request.dart';
import 'package:arrmate/presentation/widgets/app_shell.dart';
import 'package:arrmate/presentation/widgets/log_access_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/button_layout.dart';
import '../../helpers/fake_log_access_server.dart';
import '../../helpers/localized_app.dart';

void main() {
  late FakeLogAccessServer server;
  late GoRouter router;

  setUpAll(loadRobotoFont);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = FakeLogAccessServer();
    router = GoRouter(
      initialLocation: '/settings',
      routes: [
        ShellRoute(
          builder: (context, state, child) => AppShell(child: child),
          routes: [
            for (final path in ['/settings', '/movies'])
              GoRoute(
                path: path,
                builder: (context, state) => Scaffold(
                  appBar: AppBar(title: Text(path)),
                  body: const TextField(),
                ),
              ),
          ],
        ),
      ],
    );
  });

  tearDown(() => router.dispose());

  Future<LogAccessNotifier> pumpShell(
    WidgetTester tester, {
    Locale locale = testLocale,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformCapabilitiesProvider.overrideWithValue(
            PlatformCapabilities.forPlatform(
              isWeb: true,
              targetPlatform: TargetPlatform.android,
            ),
          ),
          logAccessServerFactoryProvider.overrideWithValue((_) => server),
          logAccessWakelockProvider.overrideWithValue(
            ({required bool enable}) async {},
          ),
          networkAvailabilityProvider.overrideWith((_) => const Stream.empty()),
        ],
        child: MaterialApp.router(
          theme: ThemeData(fontFamily: 'Roboto'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: locale,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(LogAccessBanner)),
    ).read(logAccessProvider.notifier);
  }

  testWidgets('should follow the user to other screens and close there', (
    tester,
  ) async {
    final access = await pumpShell(tester);
    expect(find.byIcon(Icons.sensors), findsNothing);

    await access.open();
    await tester.pumpAndSettle();
    expect(find.textContaining('MCP access open until'), findsOneWidget);

    router.go('/movies');
    await tester.pumpAndSettle();
    expect(find.text('/movies'), findsOneWidget);
    expect(find.textContaining('MCP access open until'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.textContaining('MCP access open until'), findsNothing);
    expect(server.endpoint, isNull);
  });

  testWidgets('should cover the screens outside the shell', (tester) async {
    initializeRouter('/notifications');
    router = appRouter;
    final access = await pumpShell(tester);
    await access.open();
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.textContaining('MCP access open until'), findsOneWidget);

    router.go(
      '/player',
      extra: PlaybackRequest(
        title: 'Example',
        streamUrl: Uri.parse('http://localhost/stream'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MediaPlayerScreen), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(server.endpoint, isNull);
  });

  testWidgets('should keep the screen state and the status bar space', (
    tester,
  ) async {
    final access = await pumpShell(tester);
    await tester.enterText(find.byType(TextField), 'Keep this draft');
    final closedHeight = tester.getSize(find.byType(AppBar)).height;

    await access.open();
    await tester.pumpAndSettle();
    final banner = tester.getRect(find.byIcon(Icons.sensors));
    final appBar = tester.getRect(find.byType(AppBar));

    expect(find.text('Keep this draft'), findsOneWidget);
    expect(banner.top, greaterThan(40));
    expect(appBar.top, greaterThan(banner.bottom));
    expect(appBar.height, closedHeight - 40);

    await access.close();
    await tester.pumpAndSettle();
    expect(find.text('Keep this draft'), findsOneWidget);
    expect(tester.getSize(find.byType(AppBar)).height, closedHeight);
  });

  for (final locale in const [Locale('en'), Locale('pt', 'BR'), Locale('es')]) {
    for (final textScale in const [1.0, 1.3]) {
      testWidgets('should fit 360 px in $locale at ${textScale}x', (
        tester,
      ) async {
        final access = await pumpShell(
          tester,
          locale: locale,
          textScale: textScale,
        );
        await access.open();
        await tester.pumpAndSettle();

        expectIntactButtonLabels();
        expect(tester.takeException(), isNull);
        await access.close();
      });
    }
  }
}
