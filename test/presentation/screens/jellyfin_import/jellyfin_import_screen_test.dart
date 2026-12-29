import 'dart:async';
import 'dart:convert';

import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/jellyfin_import_screen.dart';
import 'package:arrmate/presentation/screens/jellyfin_import/providers/jellyfin_import_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/localized_app.dart';
import 'jellyfin_import_fixtures.dart';

const _sizes = {'desktop': Size(1280, 800), 'phone': Size(390, 844)};

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'movie_add_defaults_radarr':
          '{"monitor":"movieAndCollection","qualityProfileId":2}',
      'series_add_defaults_sonarr': '{"monitor":"all","qualityProfileId":2}',
    }),
  );

  for (final type in JellyfinImportType.values) {
    final service = type.target.label;

    group(type.name, () {
      testWidgets('should import unmonitored whatever was used by hand', (
        tester,
      ) async {
        final catalog = FakeCatalog();
        await _pump(tester, type, _library(2), catalog);
        expect(_monitorSwitch(tester).value, isFalse);

        await _import(tester);

        expect(catalog.sentIds, [1, 2]);
        expect(catalog.sentOptions.first.monitored, isFalse);
        expect(catalog.sentOptions.first.qualityProfileId, 2);
        expect(find.text('Import finished'), findsOneWidget);
        expect(find.text('2 items added'), findsOneWidget);
      });

      testWidgets('imports without asking for a Jellyfin source path', (
        tester,
      ) async {
        final catalog = FakeCatalog();
        await _pump(tester, type, _library(1), catalog);
        expect(find.text('Map path'), findsNothing);
        expect(find.byType(TextFormField), findsNothing);
        await _import(tester);
        expect(catalog.sentOptions.single.rootFolderPath, isNotEmpty);
        expect(find.text('1 item added'), findsOneWidget);
      });

      testWidgets(
        'offers a saved mapping after path failure and retries with it',
        (tester) async {
          final catalog = FakeCatalog()
            ..failures[1] = JellyfinLinkFailure.inaccessible;
          await _pump(
            tester,
            type,
            FakeJellyfin([
              const JellyfinItem(
                id: 'item-1',
                name: 'Matilda',
                productionYear: 1996,
                providerIds: {'tmdb': '1'},
                path: '/data/movies/radarr/Matilda',
              ),
            ]),
            catalog,
          );
          await _import(tester);
          await tester.tap(find.text('Root mapping'));
          await tester.pumpAndSettle();
          expect(find.text('/data/movies/radarr/Matilda'), findsOneWidget);
          await tester.enterText(
            find.byKey(const ValueKey('jellyfin-source-root')),
            '/data/media',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          catalog.failures.clear();
          await tester.tap(find.text('Retry failed items'));
          await tester.pumpAndSettle();
          expect(catalog.sentOptions.last.rootMapping, (
            sourceRoot: '/data/media',
            targetRoot: '/library',
          ));
          expect(find.text('1 item added'), findsOneWidget);
        },
      );
      for (final roots in <List<String>>[
        ['/data/movies/radarr'],
        ['/data/movies/radarr', '/data/movies'],
        [],
      ]) {
        testWidgets(
          'describes source and destination clearly for library roots $roots',
          (tester) async {
            final jellyfin = FakeJellyfin([
              const JellyfinItem(
                id: 'item-1',
                name: 'Matilda',
                providerIds: {'tmdb': '1'},
                path: '/data/movies/radarr/Matilda',
              ),
            ])..importLibraryRoots = roots;
            await _pump(tester, type, jellyfin, FakeCatalog());
            expect(find.text('$service destination root'), findsOneWidget);
            expect(jellyfin.rootRequests, 0);
            await tester.tap(find.text('Root mapping'));
            await tester.pumpAndSettle();
            final source = tester.widget<TextFormField>(
              find.byKey(const ValueKey('jellyfin-source-root')),
            );
            final destination = tester.widget<TextFormField>(
              find.byKey(const ValueKey('jellyfin-target-root')),
            );
            expect(
              source.initialValue,
              roots.length == 1 ? '/data/movies/radarr' : '',
            );
            expect(destination.initialValue, '/library');
            expect(find.text('$service mapped root'), findsOneWidget);
            expect(
              find.text('Selected $service root: /library'),
              findsOneWidget,
            );
            expect(find.text('/data/movies/radarr/Matilda'), findsOneWidget);
            expect(
              find.textContaining(
                roots.length == 1
                    ? 'Detected from Jellyfin'
                    : 'could not be verified',
              ),
              findsOneWidget,
            );
            expect(jellyfin.rootRequests, 1);
          },
        );
      }
      testWidgets(
        'does not suggest one root for titles in different libraries',
        (tester) async {
          final jellyfin = FakeJellyfin([
            const JellyfinItem(
              id: 'item-1',
              name: 'Matilda',
              providerIds: {'tmdb': '1'},
              path: '/one/Matilda',
            ),
            const JellyfinItem(
              id: 'item-2',
              name: 'Other',
              providerIds: {'tmdb': '2'},
              path: '/two/Other',
            ),
          ])..importLibraryRoots = ['/one', '/two'];
          await _pump(tester, type, jellyfin, FakeCatalog());
          await tester.tap(find.text('Root mapping'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextFormField>(
                  find.byKey(const ValueKey('jellyfin-source-root')),
                )
                .initialValue,
            '',
          );
          expect(find.textContaining('could not be verified'), findsOneWidget);
        },
      );
      testWidgets(
        'source discovery leaves the editor responsive and never overwrites manual input',
        (tester) async {
          final jellyfin = FakeJellyfin([
            const JellyfinItem(
              id: 'item-1',
              name: 'Matilda',
              providerIds: {'tmdb': '1'},
              path: '/one/Matilda',
            ),
          ])..rootResponse = Completer<List<String>>();
          await _pump(tester, type, jellyfin, FakeCatalog());
          await tester.tap(find.text('Root mapping'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            find.textContaining('Checking Jellyfin settings'),
            findsOneWidget,
          );
          final source = find.byKey(const ValueKey('jellyfin-source-root'));
          await tester.enterText(source, '/manual');
          jellyfin.rootResponse!.complete(['/one']);
          await tester.pumpAndSettle();
          expect(find.text('/manual'), findsOneWidget);
          expect(find.text('/one'), findsNothing);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        },
      );
      testWidgets('can change and delete a saved root mapping', (tester) async {
        final catalog = FakeCatalog();
        await _pump(tester, type, _library(1), catalog);
        final sourceField = find.byKey(const ValueKey('jellyfin-source-root'));
        Future<void> edit() async {
          await tester.tap(find.text('Root mapping'));
          await tester.pumpAndSettle();
        }

        await edit();
        await tester.enterText(sourceField, '/source');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        await edit();
        expect(find.text('/source'), findsOneWidget);
        await tester.enterText(sourceField, '/new-source');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        await edit();
        expect(find.text('/new-source'), findsOneWidget);
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        await _import(tester);
        expect(catalog.sentOptions.single.rootMapping, isNull);
      });
      for (final replace in [true, false]) {
        testWidgets(
          'recovers a malformed saved mapping by ${replace ? "replacing" : "deleting"} it',
          (tester) async {
            final prefs = await SharedPreferences.getInstance();
            final key =
                'jellyfin_import_root_mapping_${base64Url.encode(utf8.encode(jsonEncode(['jellyfin', type.target.name, '/library'])))}';
            await prefs.setString(key, '{broken');
            final catalog = FakeCatalog();
            await _pump(tester, type, _library(1), catalog);
            await _import(tester);
            expect(catalog.sentIds, isEmpty);
            await tester.tap(find.text('Root mapping'));
            await tester.pumpAndSettle();
            expect(
              find.textContaining('saved mapping is invalid'),
              findsOneWidget,
            );
            if (replace) {
              await tester.enterText(
                find.byKey(const ValueKey('jellyfin-source-root')),
                '/source',
              );
              await tester.pumpAndSettle();
              await tester.tap(find.text('Save'));
            } else {
              await tester.tap(find.text('Delete'));
            }
            await tester.pumpAndSettle();
            expect(find.byType(AlertDialog), findsNothing);
            await tester.tap(find.text('Retry failed items'));
            await tester.pumpAndSettle();
            expect(catalog.sentIds, [1]);
            expect(
              catalog.sentOptions.single.rootMapping,
              replace ? (sourceRoot: '/source', targetRoot: '/library') : null,
            );
            expect(find.text('1 item added'), findsOneWidget);
          },
        );
      }
      testWidgets('excludes existing titles from the selection', (
        tester,
      ) async {
        final catalog = FakeCatalog({1});
        await _pump(tester, type, _library(2), catalog);
        await _import(tester);
        expect(catalog.sentIds, [2]);
        expect(find.text('1 item added'), findsOneWidget);
      });

      testWidgets('should warn about downloads when monitoring is on', (
        tester,
      ) async {
        final catalog = FakeCatalog();
        await _pump(tester, type, _library(1), catalog);
        final warning = find.text(
          '$service may download these items as soon as a release appears.',
        );
        expect(warning, findsNothing);

        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        expect(warning, findsOneWidget);
        await _import(tester);

        expect(catalog.sentOptions.single.monitored, isTrue);
      });

      testWidgets('should not offer an automatic search', (tester) async {
        await _pump(tester, type, _library(1), FakeCatalog());

        expect(find.byType(Switch), findsOneWidget);
        expect(
          find.textContaining(RegExp('search', caseSensitive: false)),
          findsNothing,
        );
      });

      testWidgets('should show why an item was left out', (tester) async {
        final library = FakeJellyfin([
          const JellyfinItem(id: 'a', name: 'Home video'),
          const JellyfinItem(
            id: 'b',
            name: 'Odd one',
            providerIds: {'anidb': '1'},
          ),
        ]);
        await _pump(tester, type, library, FakeCatalog());

        await tester.tap(find.text('2 items left out'));
        await tester.pumpAndSettle();

        final accepted = type == JellyfinImportType.movie
            ? 'TMDB, IMDb'
            : 'TVDB, IMDb, TMDB';
        expect(find.text('No external ID in Jellyfin'), findsOneWidget);
        expect(
          find.text('No compatible ID: $service accepts $accepted'),
          findsOneWidget,
        );
      });

      testWidgets('explains why multiple file versions cannot be imported', (
        tester,
      ) async {
        final catalog = FakeCatalog()
          ..failures[1] = JellyfinLinkFailure.multipleVersions;
        await _pump(tester, type, _library(1), catalog);
        await _import(tester);
        expect(find.text('1 item failed'), findsOneWidget);
        expect(
          find.textContaining('Multiple file versions were found'),
          findsOneWidget,
        );
      });

      if (type == JellyfinImportType.series) {
        testWidgets('explains a series without files and offers no mapping', (
          tester,
        ) async {
          final catalog = FakeCatalog()
            ..failures[1] = JellyfinLinkFailure.noMediaFiles;
          await _pump(tester, type, _library(1), catalog);
          await _import(tester);
          expect(find.text('1 item failed'), findsOneWidget);
          expect(
            find.textContaining('Jellyfin has no episode files'),
            findsOneWidget,
          );
          expect(find.text('Root mapping'), findsNothing);
          expect(find.text('Retry failed items'), findsOneWidget);
        });
      }

      testWidgets('names the title that already owns the folder', (
        tester,
      ) async {
        final catalog = FakeCatalog()
          ..failures[1] = const JellyfinFolderInUseException('Other (2001)');
        await _pump(tester, type, _library(1), catalog);
        await _import(tester);
        expect(
          find.textContaining('already belongs to "Other (2001)"'),
          findsOneWidget,
        );
        expect(find.text('Root mapping'), findsNothing);
      });

      testWidgets('should show the failure reason and retry it', (
        tester,
      ) async {
        final catalog = FakeCatalog()..failures[2] = StateError('disk full');
        await _pump(tester, type, _library(3), catalog);
        await _import(tester);
        expect(find.text('1 item failed'), findsOneWidget);
        expect(find.textContaining('disk full'), findsOneWidget);
        catalog.failures.clear();

        await tester.tap(find.text('Retry failed items'));
        await tester.pumpAndSettle();

        expect(catalog.sentIds, [1, 2, 3, 2]);
        expect(find.text('3 items added'), findsOneWidget);
        expect(find.text('Retry failed items'), findsNothing);

        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Library ${type.name}'), findsOneWidget);
      });

      testWidgets('should tell an empty library from a complete catalog', (
        tester,
      ) async {
        await _pump(tester, type, FakeJellyfin([]), FakeCatalog());

        final name = type == JellyfinImportType.movie ? 'movies' : 'series';
        expect(find.text('Nothing to import'), findsOneWidget);
        expect(find.text('No $name were found in Jellyfin.'), findsOneWidget);
        expect(find.textContaining('already has every item'), findsNothing);
      });

      testWidgets('should say when the catalog has the whole library', (
        tester,
      ) async {
        await _pump(tester, type, _library(1), FakeCatalog({1}));

        expect(
          find.text('$service already has every item with a compatible ID.'),
          findsOneWidget,
        );
      });

      testWidgets('should tell an empty library from a complete catalog', (
        tester,
      ) async {
        await _pump(tester, type, FakeJellyfin([]), FakeCatalog());

        final name = type == JellyfinImportType.movie ? 'movies' : 'series';
        expect(find.text('Nothing to import'), findsOneWidget);
        expect(find.text('No $name were found in Jellyfin.'), findsOneWidget);
        expect(find.textContaining('already has every item'), findsNothing);
      });

      testWidgets('should say when the catalog has the whole library', (
        tester,
      ) async {
        await _pump(tester, type, _library(1), FakeCatalog({1}));

        expect(
          find.text('$service already has every item with a compatible ID.'),
          findsOneWidget,
        );
      });

      testWidgets('should name the instance of the import in its summary', (
        tester,
      ) async {
        final catalog = FakeCatalog()..failures[1] = StateError('timeout');
        await _pump(tester, type, _library(1), catalog);
        await _import(tester);
        expect(find.text('From My Jellyfin to My $service'), findsOneWidget);
        expect(find.text('Retry failed items'), findsOneWidget);

        _instances(tester).remove(type.target.name);
        await tester.pumpAndSettle();

        expect(find.text('From My Jellyfin to My $service'), findsOneWidget);
        expect(
          find.text(
            'My $service is no longer configured, so the failed items cannot '
            'be retried.',
          ),
          findsOneWidget,
        );
        expect(find.text('Retry failed items'), findsNothing);
      });

      testWidgets('shows chosen profile and explains missing root folder', (
        tester,
      ) async {
        var folders = <RootFolder>[];
        await _pump(
          tester,
          type,
          _library(1),
          FakeCatalog(),
          size: const Size(390, 844),
          loadFolders: () => folders,
        );
        expect(
          find.text('Ultra-HD with a very long profile name'),
          findsOneWidget,
        );
        expect(
          find.textContaining('No root folders are configured in $service'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.text('Select all'));
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Import 1 item'),
              )
              .onPressed,
          isNull,
        );

        folders = [const RootFolder(id: 1, path: '/library')];
        await tester.ensureVisible(find.text('Retry'));
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No root folders are configured'),
          findsNothing,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Import 1 item'),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('explains missing quality profiles without hiding folders', (
        tester,
      ) async {
        await _pump(
          tester,
          type,
          _library(1),
          FakeCatalog(),
          loadProfiles: () => [],
        );
        expect(
          find.textContaining('No quality profiles are configured in $service'),
          findsOneWidget,
        );
        expect(find.text('/library'), findsOneWidget);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Import 1 item'),
              )
              .onPressed,
          isNull,
        );
      });

      testWidgets(
        'reopens with fresh candidates after backing out of summary',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final catalog = FakeCatalog();
          final navigator = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            ProviderScope(
              overrides: importOverrides(
                jellyfin: _library(2),
                catalog: catalog,
              ),
              child: MaterialApp(
                navigatorKey: navigator,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (context) =>
                              JellyfinImportScreen(initialType: type),
                        ),
                      ),
                      child: const Text('Open import'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open import'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Title 1 (2000)'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Import 1 item'));
          await tester.pumpAndSettle();
          expect(find.text('Import finished'), findsOneWidget);
          navigator.currentState!.pop();
          await tester.pumpAndSettle();
          await tester.tap(find.text('Open import'));
          await tester.pumpAndSettle();
          expect(find.text('Import finished'), findsNothing);
          expect(find.text('Title 1 (2000)'), findsNothing);
          expect(find.text('Title 2 (2000)'), findsOneWidget);
          expect(catalog.sentIds, [1]);
        },
      );

      testWidgets('should show the progress of the import', (tester) async {
        final gate = Completer<void>();
        final catalog = FakeCatalog()..beforeAdd = () => gate.future;
        await _pump(tester, type, _library(2), catalog);
        await tester.tap(find.text('Select all'));
        await tester.pump();

        await tester.tap(find.text('Import 2 items'));
        await tester.pump();

        expect(find.text('Importing: 0 of 2'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Import finished'), findsOneWidget);
      });

      for (final MapEntry(key: name, value: size) in _sizes.entries) {
        for (final locale in testSupportedLocales) {
          testWidgets('should fit a $name in $locale', (tester) async {
            final catalog = FakeCatalog()
              ..failures[1] = StateError('a long failure reason ' * 10);
            final library = FakeJellyfin([
              for (var id = 1; id <= 40; id++) testImportItem(id),
              const JellyfinItem(id: 'x', name: 'Home video'),
            ]);
            await _pump(
              tester,
              type,
              library,
              catalog,
              size: size,
              locale: locale,
            );
            await tester.tap(find.byType(SwitchListTile));
            await tester.pumpAndSettle();
            await tester.tap(find.byType(CheckboxListTile).first);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            await tester.tap(find.byType(FilledButton));
            await tester.pumpAndSettle();

            expect(find.byType(OutlinedButton), findsOneWidget);
            expect(tester.takeException(), isNull);
          });
        }
      }
    });
  }

  testWidgets('Done leaves the other in-flight import intact', (tester) async {
    final movieCatalog = FakeCatalog();
    final seriesGate = Completer<void>();
    final seriesCatalog = FakeCatalog()..beforeAdd = () => seriesGate.future;
    await _pump(
      tester,
      JellyfinImportType.series,
      _library(1),
      movieCatalog,
      otherCatalogs: {'sonarr': seriesCatalog},
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(JellyfinImportScreen)),
    );
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Import 1 item'));
    await tester.pump();
    expect(seriesCatalog.sentIds, [1]);
    expect(
      container
          .read(jellyfinImportProvider(JellyfinImportType.series))
          .run
          ?.isRunning,
      isTrue,
    );

    await tester.tap(find.text('Movies'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Import 1 item'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Import finished'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Library movie'), findsOneWidget);
    expect(
      container
          .read(jellyfinImportProvider(JellyfinImportType.series))
          .run
          ?.isRunning,
      isTrue,
    );
    seriesGate.complete();
    await tester.pumpAndSettle();
    expect(
      container
          .read(jellyfinImportProvider(JellyfinImportType.series))
          .run
          ?.addedCount,
      1,
    );
  });

  testWidgets('should keep the choices of a tab when changing tabs', (
    tester,
  ) async {
    await _pump(tester, JellyfinImportType.movie, _library(2), FakeCatalog());
    await tester.tap(find.text('Title 1 (2000)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    expect(find.text('Select items to import'), findsOneWidget);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    expect(find.text('Import 1 item'), findsOneWidget);
  });

  testWidgets('should load the options again after an error', (tester) async {
    var attempts = 0;
    await _pump(
      tester,
      JellyfinImportType.movie,
      _library(1),
      FakeCatalog(),
      onProfilesLoad: () {
        if (attempts++ == 0) throw StateError('not ready');
      },
    );
    expect(find.textContaining('not ready'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.textContaining('not ready'), findsNothing);
    expect(find.byType(SwitchListTile), findsOneWidget);
  });

  testWidgets('should wait for the options of a newly selected instance', (
    tester,
  ) async {
    var attempts = 0;
    await _pump(
      tester,
      JellyfinImportType.movie,
      _library(1),
      FakeCatalog(),
      instances: [
        ...testImportInstances,
        testImportInstance('second', InstanceType.radarr),
      ],
      onProfilesLoad: () {
        if (attempts++ == 1) throw StateError('not ready');
      },
    );

    await tester.tap(find.byTooltip('Select Radarr instance'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dns_outlined).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('not ready'), findsOneWidget);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();

    final submit = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Import 1 item'),
    );
    expect(submit.onPressed, isNull);
  });

  testWidgets('should say which service is missing', (tester) async {
    await _pump(
      tester,
      JellyfinImportType.movie,
      _library(1),
      FakeCatalog(),
      instances: [testImportInstances.last],
    );
    expect(find.text('No Radarr instance is configured'), findsOneWidget);

    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    expect(find.text('No Sonarr instance is configured'), findsOneWidget);
  });
}

FakeJellyfin _library(int count) =>
    FakeJellyfin([for (var id = 1; id <= count; id++) testImportItem(id)]);

SwitchListTile _monitorSwitch(WidgetTester tester) =>
    tester.widget(find.byType(SwitchListTile));

FakeInstancesNotifier _instances(WidgetTester tester) =>
    ProviderScope.containerOf(
          tester.element(find.byType(JellyfinImportScreen)),
        ).read(instancesProvider.notifier)
        as FakeInstancesNotifier;

Future<void> _import(WidgetTester tester) async {
  await tester.tap(find.text('Select all'));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(FilledButton));
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  JellyfinImportType type,
  FakeJellyfin jellyfin,
  FakeCatalog catalog, {
  Size size = const Size(800, 1000),
  Locale locale = testLocale,
  List<Instance>? instances,
  Map<String, FakeCatalog> otherCatalogs = const {},
  void Function()? onProfilesLoad,
  List<RootFolder> Function()? loadFolders,
  List<QualityProfile> Function()? loadProfiles,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: importOverrides(
        jellyfin: jellyfin,
        catalog: catalog,
        instances: instances,
        otherCatalogs: otherCatalogs,
        onProfilesLoad: onProfilesLoad,
        loadFolders: loadFolders,
        loadProfiles: loadProfiles,
      ),
      child: MaterialApp.router(
        routerConfig: GoRouter(
          initialLocation: '/settings/jellyfin-import',
          routes: [
            GoRoute(
              path: '/settings/jellyfin-import',
              builder: (_, _) => JellyfinImportScreen(initialType: type),
            ),
            GoRoute(
              path: '/movies',
              builder: (_, _) => const Scaffold(body: Text('Library movie')),
            ),
            GoRoute(
              path: '/series',
              builder: (_, _) => const Scaffold(body: Text('Library series')),
            ),
          ],
        ),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: locale,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
