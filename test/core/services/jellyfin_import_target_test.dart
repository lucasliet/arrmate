import 'dart:convert';
import 'dart:typed_data';

import 'package:arrmate/core/network/api_client.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/core/services/jellyfin_import_target.dart';
import 'package:arrmate/data/api/api.dart';
import 'package:arrmate/data/repositories/repositories.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final service in _services) {
    group(service.type.name, () {
      test('should send the item unmonitored by default', () async {
        final server = _FakeArr(service)..lookupResults[service.term] = [_new];

        final outcome = await service
            .createTarget(server)
            .add(service.candidate, _options());

        expect(outcome, JellyfinImportOutcome.added);
        expect(server.paths, [service.lookupPath, service.path]);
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

          expect(server.paths.where((path) => path.endsWith('/command')), []);
          final addOptions = server.addedBodies.single['addOptions'] as Map;
          expect(addOptions.keys, ['monitor']);
        }
      });

      test('should send nothing when the catalog already has it', () async {
        final server = _FakeArr(service)
          ..lookupResults[service.term] = [
            {..._new, 'id': 12},
          ];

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
        final server = _FakeArr(service)..catalog = [_new];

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
    createTarget: (server) => radarrImportTarget(
      MovieRepositoryImpl(
        RadarrApi(_instance(InstanceType.radarr), _client(server)),
      ),
    ),
  ),
  _Service(
    type: JellyfinImportType.series,
    path: '/api/v3/series',
    term: 'tvdb:20',
    createTarget: (server) => sonarrImportTarget(
      SeriesRepositoryImpl(
        SonarrApi(_instance(InstanceType.sonarr), _client(server)),
      ),
    ),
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
    item: const JellyfinItem(id: 'item', name: 'Title'),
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

  _FakeArr(this.service);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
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
    if (options.method == 'POST') {
      final body = jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>;
      addedBodies.add(body);
      return {...body, 'id': 1};
    }
    return catalog;
  }

  @override
  void close({bool force = false}) {}
}
