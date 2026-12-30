import 'dart:convert';
import 'package:arrmate/core/services/jellyfin_root_mapping_store.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'persists edits/removal and isolates each source, target and selected root',
    () async {
      const store = JellyfinRootMappingStore();
      const a = (sourceRoot: '/data/movies/radarr', targetRoot: '/data/movies');
      await store.save('j1', 'r1', '/data/movies', a);
      expect(
        await const JellyfinRootMappingStore().load('j1', 'r1', '/data/movies'),
        a,
      );
      expect(await store.load('j2', 'r1', '/data/movies'), isNull);
      expect(await store.load('j1', 'r2', '/data/movies'), isNull);
      expect(await store.load('j1', 's1', '/data/movies'), isNull);
      expect(await store.load('j1', 'r1', '/other'), isNull);
      const b = (
        sourceRoot: '/data/movies/radarr',
        targetRoot: '/data/movies/new',
      );
      await store.save('j1', 'r1', '/data/movies', b);
      expect(await store.load('j1', 'r1', '/data/movies'), b);
      await store.save('j1', 'r1', '/data/movies', null);
      expect(await store.load('j1', 'r1', '/data/movies'), isNull);
    },
  );

  test('corrupt saved mapping never falls back to automatic import', () async {
    logger.clearLogs();
    final prefs = await SharedPreferences.getInstance();
    final key =
        'jellyfin_import_root_mapping_${base64Url.encode(utf8.encode(jsonEncode(['j1', 'r1', '/data/movies'])))}';
    await prefs.setString(key, '{broken');
    await expectLater(
      const JellyfinRootMappingStore().load('j1', 'r1', '/data/movies'),
      throwsA(isA<JellyfinRootMappingMalformed>()),
    );
    expect(
      logger.logs.any(
        (entry) =>
            entry.message.contains('[JellyfinRootMappingStore]') &&
            entry.message.contains('source=j1') &&
            entry.message.contains('target=r1'),
      ),
      isTrue,
    );
  });

  test(
    'rejects path traversal and destinations outside the selected root',
    () async {
      const store = JellyfinRootMappingStore();
      for (final mapping in [
        (sourceRoot: '/source/../bad', targetRoot: '/data/movies'),
        (sourceRoot: '/source', targetRoot: '/data/movies-evil'),
      ]) {
        await expectLater(
          store.save('j1', 'r1', '/data/movies', mapping),
          throwsArgumentError,
        );
      }
      expect(await store.load('j1', 'r1', '/data/movies'), isNull);
    },
  );
}
