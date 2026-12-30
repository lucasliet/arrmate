import 'package:arrmate/core/services/logger_service.dart';
import 'package:arrmate/core/utils/jellyfin_import_paths.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const libraryPath = '/library/Title/video.mkv';

  JellyfinItem itemWith(
    List<JellyfinMediaSource> sources, {
    String? path = libraryPath,
  }) => JellyfinItem(id: 'item', path: path, mediaSources: sources);

  group('singleImportMediaPath', () {
    test('uses the library path of a .strm file instead of its URL', () {
      const path = '/library/Title/video.strm';
      final item = itemWith(const [
        JellyfinMediaSource(id: 'item', path: 'https://example.invalid/video'),
      ], path: path);

      expect(singleImportMediaPath(item), path);
    });

    test('uses the library path of a symbolic link instead of its target', () {
      final item = itemWith(const [
        JellyfinMediaSource(id: 'item', path: '/mnt/remote/release/video.mkv'),
      ]);

      expect(singleImportMediaPath(item), libraryPath);
    });

    test('uses the path of the own source when the item has none', () {
      final item = itemWith(const [
        JellyfinMediaSource(id: 'item', path: libraryPath),
      ], path: null);

      expect(singleImportMediaPath(item), libraryPath);
    });

    test('still rejects another version next to the own source', () {
      logger.clearLogs();
      final item = itemWith(const [
        JellyfinMediaSource(id: 'item', path: '/mnt/remote/release/video.mkv'),
        JellyfinMediaSource(id: '4k', path: '/library/Title/video-4k.mkv'),
      ]);

      expect(
        () => singleImportMediaPath(item),
        throwsA(JellyfinLinkFailure.multipleVersions),
      );
      expect(
        logger.logs.any(
          (entry) =>
              entry.message.contains('[JellyfinImportPaths]') &&
              entry.message.contains('video-4k.mkv'),
        ),
        isTrue,
      );
    });

    test('still rejects an invalid path of another source', () {
      logger.clearLogs();
      final item = itemWith(const [
        JellyfinMediaSource(id: 'other', path: 'https://example.invalid/video'),
      ]);

      expect(
        () => singleImportMediaPath(item),
        throwsA(JellyfinLinkFailure.invalidPath),
      );
      expect(
        logger.logs.any(
          (entry) =>
              entry.message.contains('[JellyfinImportPaths]') &&
              entry.message.contains('<https URL>'),
        ),
        isTrue,
      );
    });

    for (final url in const [
      'http://example.invalid:8080/movie/user/s3cretvalue/1.mkv',
      'https://example.invalid/d/s3cretvalue/video.mkv',
      'rtsp://user:s3cretvalue@example.invalid/video',
      'smb://user:s3cretvalue@nas/video.mkv',
    ]) {
      test('keeps credentials out of the logs for ${Uri.parse(url).scheme} '
          'path ${Uri.parse(url).path}', () {
        logger.clearLogs();
        final item = itemWith([JellyfinMediaSource(id: 'other', path: url)]);

        expect(
          () => singleImportMediaPath(item),
          throwsA(JellyfinLinkFailure.invalidPath),
        );
        expect(logger.logs, isNotEmpty);
        expect(
          logger.logs.any((entry) => entry.message.contains('s3cretvalue')),
          isFalse,
        );
      });
    }
  });

  test('knownJellyfinImportRoot ignores the target of a symbolic link', () {
    final candidate = JellyfinImportCandidate(
      item: itemWith(const [
        JellyfinMediaSource(id: 'item', path: '/mnt/remote/release/video.mkv'),
      ]),
      ids: const [],
    );

    expect(
      knownJellyfinImportRoot([candidate], ['/library', '/mnt/other']),
      '/library',
    );
  });
}
