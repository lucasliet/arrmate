import 'package:arrmate/core/utils/series_extra_files.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('seriesExtraFilesForEpisode', () {
    test('keeps extras whose episodeFileId matches the episode file', () {
      final matching = _extra(id: 1, episodeFileId: 100, path: 'ep1.srt');
      final other = _extra(id: 2, episodeFileId: 200, path: 'ep2.srt');

      final result = seriesExtraFilesForEpisode([matching, other], 100);

      expect(result, [matching]);
    });

    test('drops extras that belong to another episode file', () {
      final extras = [
        _extra(id: 1, episodeFileId: 200, path: 'other.srt'),
        _extra(id: 2, episodeFileId: 201, path: 'other.nfo'),
      ];

      expect(seriesExtraFilesForEpisode(extras, 100), isEmpty);
    });

    test('returns an empty list when the episode has no file id', () {
      final extras = [_extra(id: 1, episodeFileId: 100, path: 'ep1.srt')];

      expect(seriesExtraFilesForEpisode(extras, null), isEmpty);
      expect(seriesExtraFilesForEpisode(extras, 0), isEmpty);
      expect(seriesExtraFilesForEpisode(extras, -1), isEmpty);
    });

    test('drops extras that are not attached to any episode file', () {
      final extras = [
        _extra(id: 1, episodeFileId: null, path: 'series.nfo'),
        _extra(id: 2, episodeFileId: 100, path: 'ep1.srt'),
      ];

      expect(seriesExtraFilesForEpisode(extras, 100), [extras[1]]);
    });
  });

  group('episodeFileIdForExtras', () {
    test('uses the episode episodeFileId when it is set', () {
      final episode = _episode(episodeFileId: 100, hasFile: true);

      expect(episodeFileIdForExtras(episode), 100);
    });

    test('falls back to the embedded episode file id', () {
      final episode = _episode(
        hasFile: true,
        episodeFile: MediaFile(
          id: 55,
          relativePath: 'Show.S01E01.mkv',
          size: 10,
          dateAdded: DateTime(2024),
        ),
      );

      expect(episodeFileIdForExtras(episode), 55);
    });

    test('returns null when the episode has no file', () {
      expect(episodeFileIdForExtras(_episode()), isNull);
      expect(episodeFileIdForExtras(_episode(episodeFileId: 0)), isNull);
    });
  });
}

SeriesExtraFile _extra({
  required int id,
  required int? episodeFileId,
  required String path,
}) {
  return SeriesExtraFile(
    id: id,
    seriesId: 1,
    seasonNumber: 1,
    episodeFileId: episodeFileId,
    relativePath: path,
    extension: path.split('.').last,
    type: ExtraFileType.subtitle,
  );
}

Episode _episode({
  int? episodeFileId,
  bool hasFile = false,
  MediaFile? episodeFile,
}) {
  return Episode(
    id: 10,
    seriesId: 1,
    seasonNumber: 1,
    episodeNumber: 1,
    title: 'Pilot',
    hasFile: hasFile,
    episodeFileId: episodeFileId,
    episodeFile: episodeFile,
  );
}
