import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ExternalId.tryParse', () {
    test('should accept positive numbers for TMDB and TVDB', () {
      expect(
        ExternalId.tryParse(ExternalIdProvider.tmdb, '603')?.lookupTerm,
        'tmdb:603',
      );
      expect(
        ExternalId.tryParse(ExternalIdProvider.tvdb, 81189)?.lookupTerm,
        'tvdb:81189',
      );
    });

    test('should normalize IMDb ids', () {
      expect(
        ExternalId.tryParse(ExternalIdProvider.imdb, ' TT0133093 ')?.lookupTerm,
        'imdb:tt0133093',
      );
    });

    test('should reject missing and invalid ids', () {
      for (final raw in [null, '', '0', '-1', 'abc']) {
        expect(ExternalId.tryParse(ExternalIdProvider.tmdb, raw), isNull);
        expect(ExternalId.tryParse(ExternalIdProvider.imdb, raw), isNull);
      }
      expect(ExternalId.tryParse(ExternalIdProvider.imdb, 'nm0000206'), isNull);
    });
  });
}
