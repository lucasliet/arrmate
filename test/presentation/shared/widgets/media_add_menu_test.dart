import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/shared/widgets/media_add_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../helpers/localized_app.dart';

void main() {
  for (final type in JellyfinImportType.values) {
    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      testWidgets('offers search and import for ${type.name} at $size', (
        tester,
      ) async {
        await _pump(tester, type, true, size);
        await tester.tap(find.text('Add'));
        await tester.pumpAndSettle();
        final search = find.text(
          type == JellyfinImportType.movie
              ? 'Search for a movie'
              : 'Search for a series',
        );
        expect(search, findsOneWidget);
        expect(find.text('Import from Jellyfin'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Import from Jellyfin'));
        await tester.pumpAndSettle();
        expect(find.text('Import ${type.name}'), findsOneWidget);
      });

      testWidgets('search remains available for ${type.name} at $size', (
        tester,
      ) async {
        await _pump(tester, type, true, size);
        await tester.tap(find.text('Add'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.search));
        await tester.pumpAndSettle();
        expect(find.text('Discover ${type.name}'), findsOneWidget);
      });

      testWidgets(
        'no Jellyfin opens discovery directly for ${type.name} at $size',
        (tester) async {
          await _pump(tester, type, false, size);
          await tester.tap(find.text('Add'));
          await tester.pumpAndSettle();
          expect(find.text('Discover ${type.name}'), findsOneWidget);
          expect(find.text('Import from Jellyfin'), findsNothing);
        },
      );
    }
  }
}

Future<void> _pump(
  WidgetTester tester,
  JellyfinImportType type,
  bool hasJellyfin,
  Size size,
) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showMediaAddMenu(context, type: type, hasJellyfin: hasJellyfin),
            child: const Text('Add'),
          ),
        ),
      ),
      GoRoute(
        path: '/discover',
        builder: (_, state) => Scaffold(
          body: Text('Discover ${state.uri.queryParameters['type']}'),
        ),
      ),
      GoRoute(
        path: '/settings/jellyfin-import',
        builder: (_, state) =>
            Scaffold(body: Text('Import ${state.uri.queryParameters['type']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      locale: testLocale,
    ),
  );
}
