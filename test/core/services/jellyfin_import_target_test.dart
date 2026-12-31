import 'dart:convert';
import 'dart:typed_data';

import 'package:arrmate/core/network/api_client.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/core/services/jellyfin_import_target.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:arrmate/data/api/api.dart';
import 'package:arrmate/data/repositories/repositories.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final type in JellyfinImportType.values) {
    group('verified file linking ${type.name}', () {
      final service = _services.firstWhere((s) => s.type == type);
      JellyfinImportCandidate candidate(String source) =>
          JellyfinImportCandidate(
            item: JellyfinItem(
              id: 'item',
              path: type == JellyfinImportType.movie
                  ? '$source/Title/video.mkv'
                  : '$source/Title',
            ),
            ids: service.candidate.ids,
            episodePaths: type == JellyfinImportType.series
                ? ['$source/Title/video.mkv']
                : const [],
          );
      JellyfinImportTarget<Object> target(_FakeArr server) {
        final client = _client(server);
        if (type == JellyfinImportType.movie) {
          final api = RadarrApi(_instance(InstanceType.radarr), client);
          return radarrImportTarget(MovieRepositoryImpl(api), api: api);
        }
        final api = SonarrApi(_instance(InstanceType.sonarr), client);
        return sonarrImportTarget(SeriesRepositoryImpl(api), api: api);
      }

      _FakeArr server() => _FakeArr(service)
        ..linkMode = true
        ..lookupResults[service.term] = [_new];
      const options = JellyfinImportOptions(
        qualityProfileId: 4,
        rootFolderPath: '/library',
      );
      test(
        'infers mount roots, scans, and checks linked file records',
        () async {
          final fake = server();
          expect(
            await target(fake).add(candidate('/jellyfin'), options),
            JellyfinImportOutcome.added,
          );
          expect(fake.addedBodies.single['path'], '/library/Title');
          expect(fake.addedBodies.single['monitored'], false);
          expect(
            fake.paths,
            containsAll(['/api/v3/filesystem/mediafiles', '/api/v3/command']),
          );
          expect(fake.commandNames, [
            type == JellyfinImportType.movie ? 'RescanMovie' : 'RescanSeries',
          ]);
        },
      );
      test(
        'infers shared paths and preserves nested relative layout',
        () async {
          final fake = server()
            ..visiblePaths = ['/library/Category/Title/video.mkv']
            ..linkedPaths = ['/library/Category/Title/video.mkv'];
          expect(
            await target(
              fake,
            ).add(candidate('/mnt/jellyfin/Category'), options),
            JellyfinImportOutcome.added,
          );
          expect(fake.addedBodies.single['path'], '/library/Category/Title');
        },
      );
      test('keeps an identical path reported by Jellyfin', () async {
        final fake = server();
        expect(
          await target(fake).add(candidate('/library'), options),
          JellyfinImportOutcome.added,
        );
        expect(fake.addedBodies.single['path'], '/library/Title');
      });
      test('adds a lookup result that omits the id field', () async {
        final withoutId = Map<String, dynamic>.from(_new)..remove('id');
        final fake = server()..lookupResults[service.term] = [withoutId];
        expect(
          await target(fake).add(candidate('/jellyfin'), options),
          JellyfinImportOutcome.added,
        );
        expect(fake.addedBodies.single['path'], '/library/Title');
      });
      test('rejects an add response that omits the id field', () async {
        logger.clearLogs();
        final fake = server()..omitCreatedId = true;
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.unverified),
        );
        expect(fake.commandNames, isEmpty);
        expect(
          logger.logs.any(
            (entry) =>
                entry.message.contains('[JellyfinImportTarget]') &&
                entry.message.contains('missing valid id'),
          ),
          isTrue,
        );
      });
      test(
        'logs the specific reason for a lookup external id conflict',
        () async {
          logger.clearLogs();
          final fake = server()
            ..lookupResults[service.term] = [
              {..._new, 'imdbId': 'tt9999999'},
            ];
          await expectLater(
            target(fake).add(candidate('/jellyfin'), options),
            throwsA(JellyfinLinkFailure.conflictingPath),
          );
          expect(fake.addedBodies, isEmpty);
          expect(
            logger.logs.any(
              (entry) =>
                  entry.message.contains('[JellyfinImportTarget]') &&
                  entry.message.contains('conflicting external ids') &&
                  entry.message.contains('tt9999999'),
            ),
            isTrue,
          );
        },
      );
      test(
        'rejects and logs a lookup result that already exists with an id',
        () async {
          logger.clearLogs();
          final fake = server()
            ..lookupResults[service.term] = [
              {..._new, 'id': 5},
            ];
          await expectLater(
            target(fake).add(candidate('/jellyfin'), options),
            throwsA(JellyfinLinkFailure.conflictingPath),
          );
          expect(fake.addedBodies, isEmpty);
          expect(
            logger.logs.any(
              (entry) =>
                  entry.message.contains('[JellyfinImportTarget]') &&
                  entry.message.contains(
                    'already exists in catalog with id #5',
                  ),
            ),
            isTrue,
          );
        },
      );
      test('refuses ambiguous matching folders before writes', () async {
        logger.clearLogs();
        final fake = server()
          ..visiblePaths = [
            '/library/Title/video.mkv',
            '/library/jellyfin/Title/video.mkv',
          ];
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.invalidPath),
        );
        expect(fake.addedBodies, isEmpty);
        expect(fake.commandNames, isEmpty);
        expect(
          logger.logs.any(
            (entry) =>
                entry.message.contains('[JellyfinImportTarget]') &&
                entry.message.contains('/library/Title') &&
                entry.message.contains('/library/jellyfin/Title'),
          ),
          isTrue,
        );
      });
      test('rejects a competing inventory with additional media', () async {
        final fake = server()
          ..visiblePaths = [
            '/library/Title/video.mkv',
            '/library/jellyfin/Title/video.mkv',
            '/library/jellyfin/Title/extra.mkv',
          ];
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.invalidPath),
        );
        expect(fake.addedBodies, isEmpty);
        expect(fake.commandNames, isEmpty);
      });
      test(
        'matches the Matilda mount layout automatically and with a saved mapping',
        () async {
          final c = JellyfinImportCandidate(
            item: JellyfinItem(
              id: 'matilda',
              path: type == JellyfinImportType.movie
                  ? '/data/movies/radarr/Matilda/video.mkv'
                  : '/data/movies/radarr/Matilda',
            ),
            ids: service.candidate.ids,
            episodePaths: type == JellyfinImportType.series
                ? ['/data/movies/radarr/Matilda/video.mkv']
                : [],
          );
          for (final mapping in [
            null,
            (sourceRoot: '/data/movies/radarr', targetRoot: '/data/movies'),
          ]) {
            final fake = server()
              ..visiblePaths = ['/data/movies/Matilda/video.mkv']
              ..linkedPaths = ['/data/movies/Matilda/video.mkv'];
            expect(
              await target(fake).add(
                c,
                JellyfinImportOptions(
                  qualityProfileId: 4,
                  rootFolderPath: '/data/movies',
                  rootMapping: mapping,
                ),
              ),
              JellyfinImportOutcome.added,
            );
            expect(fake.addedBodies.single['path'], '/data/movies/Matilda');
          }
        },
      );
      test(
        'saved mapping selects its verified folder despite another candidate',
        () async {
          final fake = server()
            ..visiblePaths = [
              '/library/Title/video.mkv',
              '/library/jellyfin/Title/video.mkv',
            ]
            ..linkedPaths = ['/library/jellyfin/Title/video.mkv'];
          expect(
            await target(fake).add(
              candidate('/jellyfin'),
              options.withRootMapping((
                sourceRoot: '/jellyfin',
                targetRoot: '/library/jellyfin',
              )),
            ),
            JellyfinImportOutcome.added,
          );
          expect(fake.addedBodies.single['path'], '/library/jellyfin/Title');
        },
      );
      test(
        'stale mapping cannot silently select an automatic candidate',
        () async {
          final fake = server();
          await expectLater(
            target(fake).add(
              candidate('/jellyfin'),
              options.withRootMapping((
                sourceRoot: '/jellyfin',
                targetRoot: '/library/wrong',
              )),
            ),
            throwsA(JellyfinLinkFailure.inaccessible),
          );
          expect(fake.addedBodies, isEmpty);
          expect(fake.commandNames, isEmpty);
        },
      );
      test(
        'mapping for another source prefix leaves automatic detection intact',
        () async {
          final fake = server();
          expect(
            await target(fake).add(
              candidate('/jellyfin'),
              options.withRootMapping((
                sourceRoot: '/other',
                targetRoot: '/library/wrong',
              )),
            ),
            JellyfinImportOutcome.added,
          );
          expect(fake.addedBodies.single['path'], '/library/Title');
        },
      );
      test('rejects relative source paths', () async {
        final fake = server();
        await expectLater(
          target(fake).add(candidate('relative'), options),
          throwsA(JellyfinLinkFailure.invalidPath),
        );
        expect(fake.paths, isEmpty);
        expect(fake.addedBodies, isEmpty);
      });
      test('rejects missing target folders before lookup or writes', () async {
        final fake = server()..visiblePaths = [];
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.inaccessible),
        );
        expect(fake.lookupTerms, isEmpty);
        expect(fake.addedBodies, isEmpty);
        expect(fake.commandNames, isEmpty);
      });
      for (final status in [404, 503]) {
        test('fails closed when inventory returns HTTP $status', () async {
          final fake = server()..visibleStatus = status;
          await expectLater(
            target(fake).add(candidate('/jellyfin'), options),
            throwsA(isA<ApiError>()),
          );
          expect(fake.lookupTerms, isEmpty);
          expect(fake.addedBodies, isEmpty);
          expect(fake.commandNames, isEmpty);
        });
      }
      test('rejects unavailable or extra files before writes', () async {
        final fake = server()..visiblePaths = ['/library/Title/unrelated.mkv'];
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.inaccessible),
        );
        expect(fake.addedBodies, isEmpty);
      });
      test('rejects an unnormalizable extra file before any writes', () async {
        final fake = server()
          ..visiblePaths = [
            '/library/Title/video.mkv',
            r'/library/Title\extra.mkv',
          ];
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.inaccessible),
        );
        expect(fake.addedBodies, isEmpty);
        expect(fake.updatedBodies, isEmpty);
        expect(fake.commandNames, isEmpty);
      });
      if (type == JellyfinImportType.movie) {
        test('rejects multiple movie versions before any writes', () async {
          final fake = server()
            ..visiblePaths = [
              '/library/Title/video.mkv',
              '/library/Title/video-4k.mkv',
            ];
          final c = JellyfinImportCandidate(
            item: const JellyfinItem(
              id: 'movie',
              path: '/jellyfin/Title/video.mkv',
              mediaSources: [
                JellyfinMediaSource(
                  id: 'hd',
                  path: '/jellyfin/Title/video.mkv',
                ),
                JellyfinMediaSource(
                  id: '4k',
                  path: '/jellyfin/Title/video-4k.mkv',
                ),
              ],
            ),
            ids: service.candidate.ids,
          );
          await expectLater(
            target(fake).add(c, options),
            throwsA(JellyfinLinkFailure.multipleVersions),
          );
          expect(fake.paths, isEmpty);
          expect(fake.addedBodies, isEmpty);
          expect(fake.commandNames, isEmpty);
        }, timeout: const Timeout(Duration(seconds: 45)));
        test(
          'deduplicates a movie path repeated by its media source',
          () async {
            final fake = server();
            final c = JellyfinImportCandidate(
              item: const JellyfinItem(
                id: 'movie',
                path: '/jellyfin/Title/video.mkv',
                mediaSources: [
                  JellyfinMediaSource(
                    id: 'hd',
                    path: '/jellyfin/Title/video.mkv',
                  ),
                ],
              ),
              ids: service.candidate.ids,
            );
            expect(
              await target(fake).add(c, options),
              JellyfinImportOutcome.added,
            );
            expect(fake.addedBodies, hasLength(1));
          },
        );
      }
      for (final (path, matcher) in [
        (
          '/library/Title',
          isA<JellyfinFolderInUseException>().having(
            (error) => error.catalogTitle,
            'catalogTitle',
            'Other Title (2001)',
          ),
        ),
        ('/library/Title/Nested', equals(JellyfinLinkFailure.conflictingPath)),
      ]) {
        test('rejects a directory owned by another title at $path', () async {
          final fake = server()
            ..catalog = [
              {
                ..._new,
                'id': 9,
                'title': 'Other Title',
                'year': 2001,
                'tmdbId': 999,
                'tvdbId': 999,
                'imdbId': 'tt9999999',
                'path': path,
              },
            ];
          await expectLater(
            target(fake).add(candidate('/jellyfin'), options),
            throwsA(matcher),
          );
          expect(fake.addedBodies, isEmpty);
          expect(fake.updatedBodies, isEmpty);
          expect(fake.commandNames, isEmpty);
        });
      }
      test('excludes existing empty titles without any writes', () async {
        final fake = server()
          ..catalog = [
            {
              ..._new,
              'id': 9,
              'path': '/library/Title',
              'hasFile': false,
              'statistics': {'episodeFileCount': 0},
            },
          ];
        expect(
          await target(fake).loadCatalogIds(),
          containsAll(service.candidate.ids),
        );
        await expectLater(
          target(fake).add(candidate('/jellyfin'), options),
          throwsA(JellyfinLinkFailure.conflictingPath),
        );
        expect(fake.addedBodies, isEmpty);
        expect(fake.updatedBodies, isEmpty);
        expect(fake.commandNames, isEmpty);
      });
      test(
        'does not repoint an existing title discovered after selection',
        () async {
          final fake = server()
            ..catalog = [
              {
                ..._new,
                'id': 9,
                'path': '/library/OldTitle',
                'hasFile': false,
                'statistics': {'episodeFileCount': 0},
              },
            ];
          await expectLater(
            target(fake).add(candidate('/jellyfin'), options),
            throwsA(JellyfinLinkFailure.conflictingPath),
          );
          expect(fake.updatedBodies, isEmpty);
        },
      );
      if (type == JellyfinImportType.series) {
        test('reports a series without episode files before writes', () async {
          final fake = server();
          await expectLater(
            target(fake).add(
              JellyfinImportCandidate(
                item: candidate('/jellyfin').item,
                ids: service.candidate.ids,
              ),
              options,
            ),
            throwsA(JellyfinLinkFailure.noMediaFiles),
          );
          expect(fake.addedBodies, isEmpty);
          expect(fake.commandNames, isEmpty);
        });
        test(
          'a partial scan is not reported as success and can be retried',
          () async {
            final fake = server()
              ..visiblePaths = [
                '/library/Title/video.mkv',
                '/library/Title/video2.mkv',
              ];
            final c = JellyfinImportCandidate(
              item: candidate('/jellyfin').item,
              ids: service.candidate.ids,
              episodePaths: [
                '/jellyfin/Title/video.mkv',
                '/jellyfin/Title/video2.mkv',
              ],
            );
            final session = JellyfinImportSession();
            await expectLater(
              target(fake).add(c, options, session: session),
              throwsA(JellyfinLinkFailure.unverified),
            );
            expect(fake.addedBodies, hasLength(1));
            expect(
              await target(fake).loadCatalogIds(),
              containsAll(service.candidate.ids),
            );
            // A different run must not touch this incomplete title.
            await expectLater(
              target(fake).add(c, options),
              throwsA(JellyfinLinkFailure.conflictingPath),
            );
            expect(fake.commandNames, hasLength(1));
            fake.linkedPaths = [
              '/library/Title/video.mkv',
              '/library/Title/video2.mkv',
            ];
            expect(
              await target(fake).add(c, options, session: session),
              JellyfinImportOutcome.added,
            );
            expect(fake.addedBodies, hasLength(1));
            expect(fake.updatedBodies, isEmpty);
          },
          timeout: const Timeout(Duration(seconds: 45)),
        );
        test(
          'existing partial series is excluded and never rescanned',
          () async {
            final fake = server()
              ..catalog = [
                {
                  ..._new,
                  'id': 9,
                  'path': '/library/Title',
                  'statistics': {'episodeFileCount': 1, 'totalEpisodeCount': 2},
                },
              ]
              ..priorPaths = ['/library/Title/video.mkv'];
            expect(
              await target(fake).loadCatalogIds(),
              containsAll(service.candidate.ids),
            );
            final c = JellyfinImportCandidate(
              item: candidate('/jellyfin').item,
              ids: service.candidate.ids,
              episodePaths: [
                '/jellyfin/Title/video.mkv',
                '/jellyfin/Title/video2.mkv',
              ],
            );
            await expectLater(
              target(fake).add(c, options),
              throwsA(JellyfinLinkFailure.conflictingPath),
            );
            expect(fake.updatedBodies, isEmpty);
            expect(fake.addedBodies, isEmpty);
            expect(fake.commandNames, isEmpty);
          },
        );
      }
      test(
        'retries a confirmed new addition only within the current run',
        () async {
          final fake = server()..failCommand = true;
          final session = JellyfinImportSession();
          final item = candidate('/jellyfin');
          await expectLater(
            target(fake).add(item, options, session: session),
            throwsA(isA<ServerError>()),
          );
          expect(fake.addedBodies, hasLength(1));
          expect(fake.commandNames, isEmpty);
          fake.failCommand = false;
          await expectLater(
            target(fake).add(item, options),
            throwsA(JellyfinLinkFailure.conflictingPath),
          );
          expect(fake.commandNames, isEmpty);
          expect(
            await target(fake).add(item, options, session: session),
            JellyfinImportOutcome.added,
          );
          expect(fake.addedBodies, hasLength(1));
          expect(fake.commandNames, hasLength(1));
          expect(fake.updatedBodies, isEmpty);
        },
      );
      test(
        'a concurrently existing verified title is skipped without writes',
        () async {
          final fake = server()
            ..catalog = [
              {..._new, 'id': 9, 'path': '/library/Title'},
            ]
            ..scanned = true;
          expect(
            await target(fake).add(candidate('/jellyfin'), options),
            JellyfinImportOutcome.alreadyInCatalog,
          );
          expect(fake.addedBodies, isEmpty);
          expect(fake.updatedBodies, isEmpty);
        },
      );
    });
  }
  for (final service in _services) {
    group(service.type.name, () {
      test('should send the item unmonitored by default', () async {
        final server = _FakeArr(service)..lookupResults[service.term] = [_new];

        final outcome = await service
            .createTarget(server)
            .add(service.candidate, _options());

        expect(outcome, JellyfinImportOutcome.added);
        expect(server.paths, containsAll([service.lookupPath, service.path]));
        final body = server.addedBodies.single;
        expect(body['monitored'], isFalse);
        expect(body['addOptions'], {'monitor': 'none'});
        expect(body['qualityProfileId'], 4);
        expect(body['rootFolderPath'], '/library');
      });

      test('should never ask for a search, monitored or not', () async {
        for (final monitored in [false, true]) {
          final server = _FakeArr(service)
            ..lookupResults[service.term] = [_new];

          await service
              .createTarget(server)
              .add(service.candidate, _options(monitored: monitored));

          expect(server.commandNames, [
            service.type == JellyfinImportType.movie
                ? 'RescanMovie'
                : 'RescanSeries',
          ]);
          final addOptions = server.addedBodies.single['addOptions'] as Map;
          expect(addOptions.keys, ['monitor']);
        }
      });

      test('should send nothing when the catalog already has it', () async {
        final server = _FakeArr(service)
          ..catalog = [
            {..._new, 'id': 12, 'path': '/library/Title'},
          ]
          ..scanned = true;

        final outcome = await service
            .createTarget(server)
            .add(service.candidate, _options());

        expect(outcome, JellyfinImportOutcome.alreadyInCatalog);
        expect(server.addedBodies, isEmpty);
      });

      test('should try the next id when the first finds nothing', () async {
        final server = _FakeArr(service)
          ..lookupResults['imdb:tt0000001'] = [_new];

        await service.createTarget(server).add(service.candidate, _options());

        expect(server.lookupTerms, [service.term, 'imdb:tt0000001']);
        expect(server.addedBodies, hasLength(1));
      });

      test('should try the next id when the first lookup is refused', () async {
        final server = _FakeArr(service)
          ..refusedTerms.add(service.term)
          ..lookupResults['imdb:tt0000001'] = [_new];
        final target = service.createTarget(server);

        await target.add(service.candidate, _options());
        expect(server.addedBodies, hasLength(1));

        server.lookupResults.clear();
        server.catalog = [];
        await expectLater(
          target.add(service.candidate, _options()),
          throwsA(isA<ServerError>()),
        );
      });

      test('should refuse a result that carries another id', () async {
        final server = _FakeArr(service)
          ..lookupResults[service.term] = [
            {..._new, 'tmdbId': 999, 'tvdbId': 999, 'imdbId': 'tt9999999'},
          ];

        await expectLater(
          service.createTarget(server).add(service.candidate, _options()),
          throwsA(isA<JellyfinImportNotFoundException>()),
        );
        expect(server.addedBodies, isEmpty);
      });

      test('should read every id of the catalog', () async {
        final server = _FakeArr(service)
          ..catalog = [
            {
              ..._new,
              'hasFile': true,
              'statistics': {'episodeFileCount': 1, 'totalEpisodeCount': 1},
            },
          ];

        final ids = await service.createTarget(server).loadCatalogIds();

        expect(
          ids.map((id) => id.lookupTerm),
          containsAll([service.term, 'imdb:tt0000001']),
        );
      });
    });
  }

  test('should monitor only the movie, never its collection', () async {
    final service = _services.first;
    final server = _FakeArr(service)..lookupResults[service.term] = [_new];

    await service
        .createTarget(server)
        .add(service.candidate, _options(monitored: true));

    final body = server.addedBodies.single;
    expect(body['monitored'], isTrue);
    expect(body['addOptions'], {'monitor': 'movieOnly'});
  });

  test('should leave every season unmonitored by default', () async {
    final service = _services.last;
    final server = _FakeArr(service)..lookupResults[service.term] = [_new];

    await service.createTarget(server).add(service.candidate, _options());

    final body = server.addedBodies.single;
    expect(body['monitorNewItems'], 'none');
    expect(
      (body['seasons'] as List).map((season) => (season as Map)['monitored']),
      [false, false],
    );
  });

  test('should monitor the whole series when asked to', () async {
    final service = _services.last;
    final server = _FakeArr(service)..lookupResults[service.term] = [_new];

    await service
        .createTarget(server)
        .add(service.candidate, _options(monitored: true));

    final body = server.addedBodies.single;
    expect(body['monitored'], isTrue);
    expect(body['monitorNewItems'], 'all');
    expect(body['addOptions'], {'monitor': 'all'});
  });
}

JellyfinImportOptions _options({bool monitored = false}) {
  return JellyfinImportOptions(
    qualityProfileId: 4,
    rootFolderPath: '/library',
    monitored: monitored,
  );
}

const Map<String, dynamic> _new = {
  'id': 0,
  'title': 'Title',
  'tmdbId': 10,
  'tvdbId': 20,
  'imdbId': 'tt0000001',
  'added': '0001-01-01T00:00:00Z',
  'monitored': true,
  'seasons': [
    {'seasonNumber': 1, 'monitored': true},
    {'seasonNumber': 2, 'monitored': true},
  ],
};

final _services = [
  _Service(
    type: JellyfinImportType.movie,
    path: '/api/v3/movie',
    term: 'tmdb:10',
    createTarget: (server) {
      final api = RadarrApi(_instance(InstanceType.radarr), _client(server));
      return radarrImportTarget(MovieRepositoryImpl(api), api: api);
    },
  ),
  _Service(
    type: JellyfinImportType.series,
    path: '/api/v3/series',
    term: 'tvdb:20',
    createTarget: (server) {
      final api = SonarrApi(_instance(InstanceType.sonarr), _client(server));
      return sonarrImportTarget(SeriesRepositoryImpl(api), api: api);
    },
  ),
];

class _Service {
  final JellyfinImportType type;
  final String path;
  final String term;
  final JellyfinImportTarget<Object> Function(_FakeArr server) createTarget;

  const _Service({
    required this.type,
    required this.path,
    required this.term,
    required this.createTarget,
  });

  String get lookupPath => '$path/lookup';

  JellyfinImportCandidate get candidate => JellyfinImportCandidate(
    item: JellyfinItem(
      id: 'item',
      name: 'Title',
      path: type == JellyfinImportType.movie
          ? '/library/Title/video.mkv'
          : '/library/Title',
    ),
    episodePaths: type == JellyfinImportType.series
        ? ['/library/Title/video.mkv']
        : const [],
    ids: [
      type == JellyfinImportType.movie
          ? ExternalId.tryParse(ExternalIdProvider.tmdb, 10)!
          : ExternalId.tryParse(ExternalIdProvider.tvdb, 20)!,
      ExternalId.tryParse(ExternalIdProvider.imdb, 'tt0000001')!,
    ],
  );
}

Instance _instance(InstanceType type) => Instance(
  id: type.name,
  type: type,
  label: type.label,
  url: 'https://arr.example.com',
  apiKey: 'key',
);

ApiClient _client(_FakeArr server) => ApiClient(
  baseUrl: 'https://arr.example.com/api/v3',
  headers: const {'X-Api-Key': 'key'},
  dio: Dio()..httpClientAdapter = server,
);

class _FakeArr implements HttpClientAdapter {
  final _Service service;
  final Map<String, List<Map<String, dynamic>>> lookupResults = {};
  final Set<String> refusedTerms = {};
  final List<String> paths = [];
  final List<String> lookupTerms = [];
  final List<Map<String, dynamic>> addedBodies = [];
  List<Map<String, dynamic>> catalog = const [];
  bool linkMode = true;
  bool scanned = false;
  bool failCommand = false;
  bool omitCreatedId = false;
  int? visibleStatus;
  List<String> visiblePaths = ['/library/Title/video.mkv'];
  List<String> priorPaths = [];
  List<String> linkedPaths = ['/library/Title/video.mkv'];
  final List<Map<String, dynamic>> updatedBodies = [];
  final List<String> commandNames = [];

  _FakeArr(this.service);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    if (visibleStatus != null &&
        options.uri.path.endsWith('/filesystem/mediafiles')) {
      return ResponseBody.fromString(
        '{"message":"mock inventory unavailable"}',
        visibleStatus!,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (failCommand && options.uri.path.endsWith('/command')) {
      return ResponseBody.fromString(
        '{"message":"mock failure"}',
        503,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(_answer(options)),
      refusedTerms.contains(options.uri.queryParameters['term']) ? 503 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  Object _answer(RequestOptions options) {
    if (options.uri.path == service.lookupPath) {
      final term = options.uri.queryParameters['term']!;
      lookupTerms.add(term);
      return lookupResults[term] ?? const [];
    }
    if (linkMode && options.uri.path.endsWith('/filesystem/mediafiles')) {
      final folder = options.uri.queryParameters['path']!;
      return visiblePaths
          .where((p) => p.startsWith('$folder/') || p.startsWith('$folder\\'))
          .map((p) => {'path': p})
          .toList();
    }
    if (linkMode && options.uri.path.endsWith('/command')) {
      commandNames.add((options.data as Map)['name'] as String);
      scanned = true;
      return {'id': 1};
    }
    if (linkMode &&
        (options.uri.path.endsWith('/moviefile') ||
            options.uri.path.endsWith('/episodefile'))) {
      return (scanned ? linkedPaths : priorPaths)
          .map((p) => {'id': 1, 'path': p, 'size': 100})
          .toList();
    }
    if (linkMode && options.method == 'PUT') {
      final body = jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>;
      updatedBodies.add(body);
      fail('Unexpected update of a pre-existing title');
    }
    if (linkMode &&
        options.method == 'GET' &&
        options.uri.path.startsWith('${service.path}/')) {
      final id = int.tryParse(options.uri.path.split('/').last);
      if (id != null) return catalog.firstWhere((item) => item['id'] == id);
    }
    if (options.method == 'POST') {
      final body = jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>;
      addedBodies.add(body);
      final created = Map<String, dynamic>.from(body);
      if (omitCreatedId) {
        created.remove('id');
      } else {
        created['id'] = 1;
      }
      catalog = [...catalog, created];
      return created;
    }
    return catalog;
  }

  @override
  void close({bool force = false}) {}
}
