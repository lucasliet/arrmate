import 'dart:io';
import 'dart:ui' as ui;

import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/movies/movies_screen.dart';
import 'package:arrmate/presentation/screens/movies/providers/movies_provider.dart';
import 'package:arrmate/presentation/screens/series/providers/series_provider.dart';
import 'package:arrmate/presentation/screens/series/series_screen.dart';
import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:arrmate/presentation/tour/tour_mock_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/localized_app.dart';
import '../../screens/jellyfin_import/jellyfin_import_fixtures.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    const fonts = String.fromEnvironment('QA_FONT_DIR');
    if (fonts.isNotEmpty) {
      for (final (family, name) in [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        final loader = FontLoader(family)
          ..addFont(
            File('$fonts/$name').readAsBytes().then(ByteData.sublistView),
          );
        await loader.load();
      }
    }
  });
  for (final type in JellyfinImportType.values) {
    for (final wide in [false, true]) {
      for (final configured in [false, true]) {
        testWidgets(
          '${type.name} ${wide ? 'desktop' : 'phone'} add entry, Jellyfin=$configured',
          (tester) async {
            tester.view
              ..physicalSize = wide
                  ? const Size(1280, 800)
                  : const Size(390, 844)
              ..devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final router = GoRouter(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (_, _) => type == JellyfinImportType.movie
                      ? const MoviesScreen()
                      : const SeriesScreen(),
                ),
                GoRoute(
                  path: '/discover',
                  builder: (_, state) => Scaffold(
                    body: Text('Discover ${state.uri.queryParameters['type']}'),
                  ),
                ),
                GoRoute(
                  path: '/settings/jellyfin-import',
                  builder: (_, state) => Scaffold(
                    body: Text('Import ${state.uri.queryParameters['type']}'),
                  ),
                ),
              ],
            );
            addTearDown(router.dispose);
            final boundary = GlobalKey();
            final baseTheme = AppTheme.light(AppColorScheme.blue);
            final theme = const String.fromEnvironment('QA_FONT_DIR').isNotEmpty
                ? baseTheme.copyWith(
                    textTheme: baseTheme.textTheme.apply(fontFamily: 'Roboto'),
                    primaryTextTheme: baseTheme.primaryTextTheme.apply(
                      fontFamily: 'Roboto',
                    ),
                  )
                : baseTheme;
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  currentRadarrInstanceProvider.overrideWithValue(null),
                  currentSonarrInstanceProvider.overrideWithValue(null),
                  currentJellyfinInstanceProvider.overrideWithValue(
                    configured
                        ? testImportInstance('jellyfin', InstanceType.jellyfin)
                        : null,
                  ),
                  filteredMoviesProvider.overrideWithValue(
                    AsyncData(TourMockData.movies()),
                  ),
                  filteredSeriesProvider.overrideWithValue(
                    AsyncData(TourMockData.series()),
                  ),
                ],
                child: RepaintBoundary(
                  key: boundary,
                  child: MaterialApp.router(
                    routerConfig: router,
                    localizationsDelegates: testLocalizationsDelegates,
                    supportedLocales: testSupportedLocales,
                    locale: testLocale,
                    theme: theme,
                    debugShowCheckedModeBanner: false,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              wide
                  ? find.text(
                      type == JellyfinImportType.movie
                          ? 'Add movie'
                          : 'Add series',
                    )
                  : find.byType(FloatingActionButton),
            );
            await tester.pumpAndSettle();
            if (!configured) {
              expect(find.text('Discover ${type.name}'), findsOneWidget);
              expect(find.text('Import from Jellyfin'), findsNothing);
              return;
            }
            expect(find.text('Import from Jellyfin'), findsOneWidget);
            const evidenceDir = String.fromEnvironment('QA_EVIDENCE_DIR');
            if (evidenceDir.isNotEmpty) {
              final image = await tester.runAsync(() async {
                final render =
                    boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final image = await render.toImage();
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                image.dispose();
                return bytes!.buffer.asUint8List();
              });
              File(
                '$evidenceDir/${type.name}-${wide ? 'desktop' : 'phone'}-add.png',
              ).writeAsBytesSync(image!);
            }
            Navigator.of(
              tester.element(find.text('Import from Jellyfin')),
            ).pop();
            await tester.pumpAndSettle();
            expect(find.text('Import from Jellyfin'), findsNothing);
            expect(
              find.byType(
                type == JellyfinImportType.movie ? MoviesScreen : SeriesScreen,
              ),
              findsOneWidget,
            );
            await tester.tap(
              wide
                  ? find.text(
                      type == JellyfinImportType.movie
                          ? 'Add movie'
                          : 'Add series',
                    )
                  : find.byType(FloatingActionButton),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Import from Jellyfin'));
            await tester.pumpAndSettle();
            expect(find.text('Import ${type.name}'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
