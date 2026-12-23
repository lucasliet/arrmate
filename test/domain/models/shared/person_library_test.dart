import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('personNameKey', () {
    test('should ignore case, spacing and accents', () {
      expect(personNameKey('  Penélope   CRUZ '), 'penelope cruz');
      expect(personNameKey('Mads Mikkelsen'), 'mads mikkelsen');
      expect(personNameKey('成龍'), '成龍');
    });
  });

  group('MovieCreditIndex', () {
    final index = MovieCreditIndex.fromJson(const [
      {'personName': 'Chris Evans', 'personTmdbId': 1, 'movieMetadataId': 10},
      {'personName': 'Chris Evans', 'personTmdbId': 2, 'movieMetadataId': 20},
      {'personName': 'Penélope Cruz', 'movieMetadataId': 30},
      {'personName': null, 'movieMetadataId': 40},
      'garbage',
    ]);

    test('should tell namesakes apart by TMDB id', () {
      expect(
        index.metadataIdsOf(const PersonQuery(name: 'Chris Evans', tmdbId: 1)),
        {10},
      );
    });

    test('should match by name when the id is unknown', () {
      expect(index.metadataIdsOf(const PersonQuery(name: 'chris evans')), {
        10,
        20,
      });
      expect(index.metadataIdsOf(const PersonQuery(name: 'Penelope Cruz')), {
        30,
      });
    });
  });

  test('CreditEntry should read a Radarr credit', () {
    final entry = CreditEntry.fromRadarrJson(const {
      'personName': 'Jackie Chan',
      'personTmdbId': 18897,
      'movieMetadataId': 7,
      'type': 'cast',
      'character': 'Wong',
      'order': 0,
      'images': [
        {
          'coverType': 'headshot',
          'url': '/MediaCoverProxy/abc/chan.jpg',
          'remoteUrl': 'https://image.tmdb.org/t/p/original/chan.jpg',
        },
      ],
    });

    expect(
      entry,
      const CreditEntry(
        name: 'Jackie Chan',
        personTmdbId: 18897,
        movieMetadataId: 7,
        isCast: true,
        character: 'Wong',
        order: 0,
        imageUrl: 'https://image.tmdb.org/t/p/w185/chan.jpg',
      ),
    );
  });
}
