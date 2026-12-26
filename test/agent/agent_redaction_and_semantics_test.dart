import 'dart:convert';

import 'package:arrmate/agent/agent_dtos.dart';
import 'package:arrmate/agent/agent_error.dart';
import 'package:arrmate/agent/agent_redaction.dart';
import 'package:arrmate/agent/agent_semantics_snapshot.dart';
import 'package:arrmate/core/constants/semantics_identifiers.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/l10n/generated/app_localizations.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/activity/providers/torrent_file_providers.dart';
import 'package:arrmate/presentation/screens/activity/qbittorrent/torrent_peers_sheet.dart';
import 'package:arrmate/presentation/screens/activity/qbittorrent/torrent_trackers_sheet.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_list_item.dart';
import 'package:arrmate/presentation/screens/movies/widgets/movie_card.dart';
import 'package:arrmate/presentation/screens/movies/widgets/movie_list_tile.dart';
import 'package:arrmate/presentation/screens/series/widgets/series_card.dart';
import 'package:arrmate/presentation/screens/series/widgets/series_list_tile.dart';
import 'package:arrmate/presentation/screens/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:ui' show SemanticsAction, Tristate;
import 'package:flutter/rendering.dart';
import '../helpers/semantics_node_finder.dart';

class _FixedInstancesNotifier extends InstancesNotifier {
  final List<Instance> _initial;

  _FixedInstancesNotifier(this._initial);

  @override
  InstancesState build() {
    return InstancesState(instances: _initial, isLoading: false);
  }
}

Torrent _sampleTorrent({String? hash}) {
  final effectiveHash = hash ?? 'a' * 40;
  return Torrent(
    hash: effectiveHash,
    name: 'Dune.2021.1080p.BluRay.x264-GROUP',
    size: 4_000_000_000,
    progress: 1.0,
    dlspeed: 0,
    upspeed: 1024,
    eta: 0,
    ratio: 1.5,
    status: TorrentStatus.uploading,
    state: 'uploading',
    tags: const ['arrmate'],
    savePath: '/downloads',
    numSeeds: 5,
    numLeechs: 1,
    downloaded: 4_000_000_000,
    uploaded: 6_000_000_000,
    amountLeft: 0,
    addedOn: 1700000000,
    priority: 1,
    seedingTime: 86400,
    magnetUri:
        'magnet:?xt=urn:btih:$effectiveHash&tr=https://tracker.private/passkey99',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DTO and text redaction', () {
    test('AgentDtos.instance omits secrets and strips URL userinfo', () {
      final instance = Instance(
        id: 'inst-1',
        type: InstanceType.radarr,
        label: 'Main Radarr',
        url: 'http://user:supersecretpass@radarr.home:7878/radarr?token=xyz',
        apiKey: 'my-secret-api-key',
        headers: [
          InstanceHeader(name: 'Authorization', value: 'Basic dXNlcjpwYXNz'),
        ],
        userSession: const InstanceUserSession(
          accessToken: 'jellyfin-session-token',
          deviceId: 'dev-1',
          userName: 'admin',
        ),
        ownedApiKey: 'owned-key-secret',
        ownedApiKeyDevice: 'dev-tag',
      );

      final dto = AgentDtos.instance(instance);
      final encoded = jsonEncode(dto);
      expect(dto['url'], 'http://radarr.home:7878/radarr');
      expect(dto.containsKey('apiKey'), isFalse);
      expect(dto.containsKey('headers'), isFalse);
      expect(dto.containsKey('userSession'), isFalse);
      expect(dto.containsKey('ownedApiKey'), isFalse);
      expect(dto.containsKey('ownedApiKeyDevice'), isFalse);
      expect(encoded, isNot(contains('supersecretpass')));
      expect(encoded, isNot(contains('my-secret-api-key')));
      expect(encoded, isNot(contains('dXNlcjpwYXNz')));
      expect(encoded, isNot(contains('jellyfin-session-token')));
      expect(encoded, isNot(contains('owned-key-secret')));
    });

    test('AgentDtos.torrent omits magnetUri', () {
      final dto = AgentDtos.torrent(_sampleTorrent());
      expect(dto.containsKey('magnetUri'), isFalse);
      expect(jsonEncode(dto), isNot(contains('magnet:')));
      expect(jsonEncode(dto), isNot(contains('passkey99')));
    });

    test(
      'sanitizeAgentText redacts scheme:// URIs and removes magnet: while keeping release names',
      () {
        const input =
            'Release Dune.2021.1080p.BluRay.x264-GROUP.mkv from '
            'https://private.tracker.org/announce/passkey12345?uid=9 and '
            'magnet:?xt=urn:btih:abcdef123456&dn=Dune';
        final sanitized = sanitizeAgentText(input);
        expect(sanitized, contains('Dune.2021.1080p.BluRay.x264-GROUP.mkv'));
        expect(sanitized, contains('https://[redacted]'));
        expect(sanitized, isNot(contains('passkey12345')));
        expect(sanitized, isNot(contains('private.tracker.org')));
        expect(sanitized, isNot(contains('magnet:')));
      },
    );

    test(
      'invalidParams keeps dotted agent action names and still redacts hosts',
      () {
        for (final action in [
          'instances.add',
          'navigate.tab',
          'queue.remove',
          'torrents.delete',
        ]) {
          final error = AgentError.invalidParams(
            'Missing required parameter(s) "label".',
            details: {'action': action},
          );
          expect(error.message, contains(action));
          expect(error.message, isNot(contains('[host]')));
          expect(error.toJson()['message'], contains(action));
          expect(error.toJson()['message'], isNot(contains('[host]')));
        }

        final hostError = AgentError.invalidParams(
          'Failed host lookup: media.home.arpa.',
        );
        expect(hostError.message, contains('[host]'));
        expect(hostError.message, isNot(contains('media.home.arpa')));
      },
    );

    test(
      'external text that collides with a catalog action name is still redacted',
      () {
        const collidingInputs = [
          'http://queue.list.internal:8989/api',
          'Failed host lookup: instances.add.home.arpa',
          'connect ECONNREFUSED queue.remove.corp.local:7878',
        ];
        for (final input in collidingInputs) {
          final redacted = redactErrorMessage(input);
          expect(redacted, isNot(contains('queue.list')));
          expect(redacted, isNot(contains('instances.add')));
          expect(redacted, isNot(contains('queue.remove')));
          expect(
            redacted.contains('[host]') ||
                redacted.contains('[url]') ||
                redacted.contains('[redacted]'),
            isTrue,
          );
        }

        final collision = AgentError.invalidParams(
          'Failed host lookup: instances.add.home.arpa at '
          'http://queue.list.internal:8989/api.',
          details: {'action': 'instances.add'},
        );
        expect(collision.message, contains('for action "instances.add".'));
        expect(collision.message, isNot(contains('instances.add.home.arpa')));
        expect(collision.message, isNot(contains('queue.list.internal')));
        expect(collision.toJson()['message'], contains('instances.add'));
        expect(
          collision.toJson()['message'],
          isNot(contains('instances.add.home.arpa')),
        );
        expect(
          collision.toJson()['message'],
          isNot(contains('queue.list.internal')),
        );
      },
    );

    test('isSemanticsRouteAllowed enforces allowlist and fails closed', () {
      expect(isSemanticsRouteAllowed('/movies'), isTrue);
      expect(isSemanticsRouteAllowed('/movies/42'), isTrue);
      expect(isSemanticsRouteAllowed('/series/1/season/2'), isTrue);
      expect(isSemanticsRouteAllowed('/calendar'), isTrue);
      expect(isSemanticsRouteAllowed('/activity'), isTrue);
      expect(isSemanticsRouteAllowed('/discover'), isTrue);

      expect(isSemanticsRouteAllowed('/settings'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/logs'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/backup'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/diagnostics'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/instance/1'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/notifications'), isFalse);
      expect(isSemanticsRouteAllowed('/settings/assistant'), isFalse);
      expect(isSemanticsRouteAllowed('/notifications'), isFalse);
      expect(isSemanticsRouteAllowed('/player'), isFalse);
      expect(isSemanticsRouteAllowed('/unknown-route'), isFalse);
      expect(isSemanticsRouteAllowed(null), isFalse);
      expect(isSemanticsRouteAllowed(''), isFalse);
    });
  });

  group('Top-of-stack route & semantics snapshot', () {
    testWidgets(
      'resolves /notifications pushed over /activity and returns no text',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final router = GoRouter(
            initialLocation: '/activity',
            routes: [
              GoRoute(
                path: '/notifications',
                builder: (_, _) => const Scaffold(
                  body: Text(
                    'Sensitive notification payload ntfy-topic-secret',
                  ),
                ),
              ),
              ShellRoute(
                builder: (_, _, child) => Scaffold(body: child),
                routes: [
                  GoRoute(
                    path: '/activity',
                    builder: (_, _) =>
                        const Center(child: Text('Activity Body')),
                  ),
                ],
              ),
            ],
          );
          addTearDown(router.dispose);

          await tester.pumpWidget(MaterialApp.router(routerConfig: router));
          await tester.pumpAndSettle();

          expect(resolveTopRouteUri(router)?.path, '/activity');
          final activitySnap = captureSemanticsSnapshot(
            routePath: resolveTopRouteUri(router)?.path,
          );
          expect(activitySnap.textAllowed, isTrue);
          expect(jsonEncode(activitySnap.nodes), contains('Activity Body'));

          // Push /notifications imperatively on top of /activity.
          router.push('/notifications');
          await tester.pumpAndSettle();

          // currentConfiguration.uri still points to /activity, but top-of-stack
          // resolution unwraps ImperativeRouteMatch to /notifications.
          expect(
            router.routerDelegate.currentConfiguration.uri.path,
            '/activity',
          );
          expect(resolveTopRouteUri(router)?.path, '/notifications');

          final notifSnap = captureSemanticsSnapshot(
            routePath: resolveTopRouteUri(router)?.path,
          );
          expect(notifSnap.textAllowed, isFalse);
          expect(notifSnap.nodes, isEmpty);
          expect(
            jsonEncode(notifSnap.toJson()),
            isNot(contains('ntfy-topic-secret')),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Settings tab snapshot contains no text even with credentials in instance URL',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final secretInstance = Instance(
            id: 'sec-1',
            type: InstanceType.radarr,
            label: 'Secret Radarr',
            url: 'http://u:supersecret123@private-host.lan:7878',
            apiKey: 'secret-api-key',
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                instancesProvider.overrideWith(
                  () => _FixedInstancesNotifier([secretInstance]),
                ),
              ],
              child: const MaterialApp(
                locale: Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: SettingsScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Verify the raw URL is indeed rendered on SettingsScreen.
          expect(find.textContaining('supersecret123'), findsOneWidget);

          // Snapshot on /settings must return zero text.
          final snap = captureSemanticsSnapshot(routePath: '/settings');
          expect(snap.textAllowed, isFalse);
          expect(snap.nodes, isEmpty);
          final encoded = jsonEncode(snap.toJson());
          expect(encoded, isNot(contains('supersecret123')));
          expect(encoded, isNot(contains('private-host.lan')));
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'omits tracker passkey and peer sheet text by identifier, and omits obscureText',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final torrent = _sampleTorrent();
          const trackerPasskey = 'PASSKEY_SECRET_987654321';

          await tester.pumpWidget(
            ProviderScope(
              key: const ValueKey('trackers-scope'),
              overrides: [
                torrentTrackersProvider(torrent.hash).overrideWith(
                  (_) async => [
                    const TorrentTracker(
                      url:
                          'https://tracker.private.test/announce/$trackerPasskey',
                      status: TorrentTrackerStatus.working,
                      tier: 0,
                      numPeers: 10,
                      numSeeds: 8,
                      numLeeches: 2,
                      numDownloaded: 4,
                      message: 'OK',
                    ),
                  ],
                ),
              ],
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: Column(
                    children: [
                      const TextField(
                        obscureText: true,
                        decoration: InputDecoration(labelText: 'Secret Field'),
                      ),
                      Expanded(child: TorrentTrackersSheet(torrent: torrent)),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.enterText(find.byType(TextField), 'my-hidden-password');
          await tester.pumpAndSettle();

          final snap = captureSemanticsSnapshot(routePath: '/activity');
          expect(snap.textAllowed, isTrue);
          expect(snap.modal.open, isTrue);
          expect(snap.modal.type, 'sheet');
          expect(
            snap.modal.identifier,
            SemanticsIdentifiers.torrentTrackersSheet,
          );

          final encoded = jsonEncode(snap.toJson());
          expect(encoded, isNot(contains(trackerPasskey)));
          expect(encoded, isNot(contains('tracker.private.test')));
          expect(encoded, isNot(contains('my-hidden-password')));
          expect(encoded, contains(SemanticsIdentifiers.torrentTrackersSheet));

          // Verify TorrentPeersSheet also omits peer IP text by identifier.
          await tester.pumpWidget(
            ProviderScope(
              key: const ValueKey('peers-scope'),
              overrides: [
                torrentPeersProvider(torrent.hash).overrideWith(
                  (_) async => [
                    const TorrentPeer(
                      ip: '203.0.113.42',
                      port: 51413,
                      connection: 'BT',
                      country: 'BR',
                      client: 'qBittorrent',
                      progress: 0.8,
                      dlSpeed: 1024,
                      upSpeed: 512,
                      downloaded: 2048,
                      uploaded: 1024,
                      relevance: 0.5,
                      flags: 'D',
                    ),
                  ],
                ),
              ],
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(body: TorrentPeersSheet(torrent: torrent)),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final peerSnap = captureSemanticsSnapshot(routePath: '/activity');
          expect(
            peerSnap.modal.identifier,
            SemanticsIdentifiers.torrentPeersSheet,
          );
          expect(
            jsonEncode(peerSnap.toJson()),
            isNot(contains('203.0.113.42')),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Semantics(selected:) exposes selected torrent, movie, and series items',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final semanticsHandle = tester.ensureSemantics();
        try {
          final torrent = _sampleTorrent();
          final movie = Movie(
            guid: 1,
            tmdbId: 438631,
            title: 'Dune',
            sortTitle: 'dune',
            year: 2021,
            runtime: 155,
            status: MovieStatus.released,
            isAvailable: true,
            minimumAvailability: MovieStatus.released,
            monitored: true,
            qualityProfileId: 1,
            added: DateTime.utc(2026, 1, 1),
          );
          final series = Series(
            guid: 1,
            tvdbId: 371980,
            title: 'Severance',
            sortTitle: 'severance',
            year: 2022,
            status: SeriesStatus.continuing,
            seriesType: SeriesType.standard,
            added: DateTime.utc(2026, 1, 1),
          );

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: ListView(
                    children: [
                      TorrentListItem(torrent: torrent, isSelected: true),
                      SizedBox(
                        height: 180,
                        child: MovieCard(movie: movie, isSelected: true),
                      ),
                      MovieListTile(movie: movie, isSelected: false),
                      SizedBox(
                        height: 180,
                        child: SeriesCard(series: series, isSelected: true),
                      ),
                      SeriesListTile(series: series, isSelected: true),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final snap = captureSemanticsSnapshot(routePath: '/activity');
          expect(snap.selectionActive, isTrue);
          expect(snap.selectedCount, 4);
          expect(
            snap.selectedLabels.any((label) => label.contains('Dune')),
            isTrue,
          );
          expect(
            snap.selectedLabels.any((label) => label.contains('Severance')),
            isTrue,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
    testWidgets(
      'selection snapshot ignores selected NavigationBar and TabBar tabs',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: DefaultTabController(
                  length: 2,
                  child: Scaffold(
                    bottomNavigationBar: NavigationBar(
                      selectedIndex: 0,
                      destinations: const [
                        NavigationDestination(
                          icon: Icon(Icons.home),
                          label: 'Home',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.settings),
                          label: 'Settings',
                        ),
                      ],
                    ),
                    body: const Column(
                      children: [
                        TabBar(
                          tabs: [
                            Tab(text: 'One'),
                            Tab(text: 'Two'),
                          ],
                        ),
                        Expanded(child: SizedBox.shrink()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final snap = captureSemanticsSnapshot(routePath: '/activity');
          expect(snap.selectionActive, isFalse);
          expect(snap.selectedCount, 0);
          expect(snap.selectedLabels, isEmpty);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
    testWidgets(
      'selection, label and tap share one SemanticsNode across all 5 items',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final semanticsHandle = tester.ensureSemantics();
        try {
          final torrent = _sampleTorrent();
          Movie buildMovie(int id, String title) => Movie(
            guid: id,
            tmdbId: id,
            title: title,
            sortTitle: title.toLowerCase(),
            year: 2021,
            runtime: 155,
            status: MovieStatus.released,
            isAvailable: true,
            minimumAvailability: MovieStatus.released,
            monitored: true,
            qualityProfileId: 1,
            added: DateTime.utc(2026, 1, 1),
          );
          Series buildSeries(int id, String title) => Series(
            guid: id,
            tvdbId: id,
            title: title,
            sortTitle: title.toLowerCase(),
            year: 2022,
            status: SeriesStatus.continuing,
            seriesType: SeriesType.standard,
            added: DateTime.utc(2026, 1, 1),
          );

          final taps = <String, int>{};
          void recordTap(String key) {
            taps[key] = (taps[key] ?? 0) + 1;
          }

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        TorrentListItem(
                          torrent: torrent,
                          isSelected: true,
                          onTap: () => recordTap('torrent'),
                        ),
                        SizedBox(
                          height: 200,
                          child: MovieCard(
                            movie: buildMovie(1, 'Selected Movie'),
                            isSelected: true,
                            onTap: () => recordTap('movieCard'),
                          ),
                        ),
                        MovieListTile(
                          movie: buildMovie(2, 'Unselected Movie'),
                          isSelected: false,
                          onTap: () => recordTap('movieTile'),
                        ),
                        SizedBox(
                          height: 200,
                          child: SeriesCard(
                            series: buildSeries(3, 'Selected Series'),
                            isSelected: true,
                            onTap: () => recordTap('seriesCard'),
                          ),
                        ),
                        SeriesListTile(
                          series: buildSeries(4, 'Unselected Series'),
                          isSelected: false,
                          onTap: () => recordTap('seriesTile'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final root = rootSemanticsNode(tester)!;
          const expectedSelection = {
            'Dune': true,
            'Selected Movie': true,
            'Unselected Movie': false,
            'Selected Series': true,
            'Unselected Series': false,
          };

          for (final entry in expectedSelection.entries) {
            final nodes = collectSemanticsNodes(root, (node) {
              final data = node.getSemanticsData();
              return data.label.contains(entry.key) &&
                  data.hasAction(SemanticsAction.tap);
            });
            expect(nodes, hasLength(1), reason: entry.key);
            final data = nodes.single.getSemanticsData();
            expect(
              data.flagsCollection.isSelected,
              entry.value ? Tristate.isTrue : Tristate.isFalse,
              reason: entry.key,
            );
          }

          final selectedNodes = collectSemanticsNodes(
            root,
            (node) =>
                node.getSemanticsData().flagsCollection.isSelected ==
                Tristate.isTrue,
          );
          expect(selectedNodes, hasLength(3));

          final snap = captureSemanticsSnapshot(routePath: '/activity');
          expect(snap.selectedCount, 3);
          expect(snap.selectionActive, isTrue);

          final torrentNode = collectSemanticsNodes(root, (node) {
            final data = node.getSemanticsData();
            return data.label.contains('Dune') &&
                data.hasAction(SemanticsAction.tap);
          }).single;
          semanticsOwner(
            tester,
          ).performAction(torrentNode.id, SemanticsAction.tap);
          await tester.pump();
          expect(taps['torrent'], 1);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });
}
