import 'package:arrmate/core/utils/jellyfin_import_classifier.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('movies', () {
    test('should accept TMDB or IMDb and prefer TMDB', () {
      final batch = _classify(JellyfinImportType.movie, [
        _item('both', {'imdb': 'tt0133093', 'tmdb': '603'}),
        _item('imdb', {'imdb': 'tt1375666'}),
      ]);

      expect(batch.candidates.map((candidate) => candidate.id), [
        'both',
        'imdb',
      ]);
      expect(batch.candidates.first.ids.map((id) => id.lookupTerm), [
        'tmdb:603',
        'imdb:tt0133093',
      ]);
    });

    test('should leave out a movie that only has a TVDB id', () {
      final batch = _classify(JellyfinImportType.movie, [
        _item('tvdb', {'tvdb': '169'}),
      ]);

      expect(batch.candidates, isEmpty);
      expect(
        batch.excluded.single.reason,
        JellyfinExclusionReason.noCompatibleId,
      );
    });
  });

  group('series', () {
    test('should accept TVDB, IMDb or TMDB, in that order', () {
      final batch = _classify(JellyfinImportType.series, [
        _item('all', {'tmdb': '1396', 'imdb': 'tt0903747', 'tvdb': '81189'}),
        _item('imdb', {'imdb': 'tt2788316'}),
        _item('tmdb', {'tmdb': '95396'}),
      ]);

      expect(batch.candidates.map((candidate) => candidate.id), [
        'all',
        'imdb',
        'tmdb',
      ]);
      expect(batch.candidates.first.ids.map((id) => id.lookupTerm), [
        'tvdb:81189',
        'imdb:tt0903747',
        'tmdb:1396',
      ]);
    });
  });

  for (final type in JellyfinImportType.values) {
    group('every type (${type.name})', () {
      test('should count items the catalog already has by any id', () {
        final batch = _classify(
          type,
          [
            _item('by-tmdb', {'tmdb': '603'}),
            _item('by-imdb', {'tmdb': '999', 'imdb': 'TT0133093'}),
            _item('missing', {'tmdb': '27205'}),
          ],
          catalogIds: {
            ExternalId.tryParse(ExternalIdProvider.tmdb, 603)!,
            ExternalId.tryParse(ExternalIdProvider.imdb, 'tt0133093')!,
          },
        );

        expect(batch.existingCount, 2);
        expect(batch.candidates.single.id, 'missing');
        expect(batch.excluded, isEmpty);
      });

      test('should tell a missing id from an invalid one', () {
        final batch = _classify(type, [
          _item('none', const {}),
          _item('invalid', {'tmdb': '0'}),
        ]);

        expect(batch.candidates, isEmpty);
        expect(batch.excluded.map((excluded) => excluded.reason), [
          JellyfinExclusionReason.noExternalId,
          JellyfinExclusionReason.noCompatibleId,
        ]);
      });

      test('should offer a title listed twice only once, across pages', () {
        final classifier = JellyfinImportClassifier(
          type: type,
          catalogIds: const {},
        );

        final first = classifier.classify([
          _item('hd', {'tmdb': '603'}),
        ]);
        final second = classifier.classify([
          _item('4k', {'tmdb': '603'}),
        ]);

        expect(first.candidates.single.id, 'hd');
        expect(second.candidates, isEmpty);
        expect(
          second.excluded.single.reason,
          JellyfinExclusionReason.duplicate,
        );
      });
    });
  }
}

JellyfinImportBatch _classify(
  JellyfinImportType type,
  List<JellyfinItem> items, {
  Set<ExternalId> catalogIds = const {},
}) {
  return JellyfinImportClassifier(
    type: type,
    catalogIds: catalogIds,
  ).classify(items);
}

JellyfinItem _item(String id, Map<String, String> providerIds) =>
    JellyfinItem(id: id, name: id, providerIds: providerIds);
