import 'package:equatable/equatable.dart';

import '../movie/movie.dart';
import 'media_credits.dart';

const _accents = {
  'a': 'àáâãäåāăą',
  'c': 'çćč',
  'd': 'ďđ',
  'e': 'èéêëēėęě',
  'g': 'ğ',
  'i': 'ìíîïīı',
  'l': 'ł',
  'n': 'ñńň',
  'o': 'òóôõöøōő',
  'r': 'ř',
  's': 'śšş',
  't': 'ťţ',
  'u': 'ùúûüūůű',
  'y': 'ýÿ',
  'z': 'źżž',
};

final Map<int, int> _accentFolding = {
  for (final MapEntry(key: base, value: accented) in _accents.entries)
    for (final rune in accented.runes) rune: base.codeUnitAt(0),
};

final _whitespace = RegExp(r'\s+');

/// Reduces a person name to a form comparable across metadata sources, which
/// disagree on case, spacing and accents.
String personNameKey(String name) {
  final lower = name.trim().toLowerCase().replaceAll(_whitespace, ' ');
  return String.fromCharCodes(
    lower.runes.map((rune) => _accentFolding[rune] ?? rune),
  );
}

/// Identifies a credited person whose other titles are looked up in the
/// library, and the title the lookup starts from.
class PersonQuery extends Equatable {
  /// Name of the person.
  final String name;

  /// TMDB id of the person, when the credit came from a Radarr source.
  final int? tmdbId;

  /// TMDB id of the movie to leave out, when the person was picked there.
  final int? excludedMovieTmdbId;

  /// TVDB id of the series to leave out, when the person was picked there.
  final int? excludedSeriesTvdbId;

  /// Creates a [PersonQuery].
  const PersonQuery({
    required this.name,
    this.tmdbId,
    this.excludedMovieTmdbId,
    this.excludedSeriesTvdbId,
  });

  @override
  List<Object?> get props => [
    name,
    tmdbId,
    excludedMovieTmdbId,
    excludedSeriesTvdbId,
  ];
}

/// Movies found for a person, and those that could not be checked.
class PersonMovies extends Equatable {
  /// Movies the person is credited in.
  final List<Movie> movies;

  /// Library ids of the movies whose credits could not be read and which may
  /// credit the person as well. Empty when [movies] is the whole answer.
  final List<int> uncheckedIds;

  /// Creates a [PersonMovies].
  const PersonMovies({this.movies = const [], this.uncheckedIds = const []});

  @override
  List<Object?> get props => [movies, uncheckedIds];
}

/// Maps every person credited in the Radarr library to the movies they
/// worked on, as movie metadata ids.
class MovieCreditIndex {
  final Map<int, Set<int>> _byTmdbId;
  final Map<String, Set<int>> _byName;

  const MovieCreditIndex._(this._byTmdbId, this._byName);

  /// Creates an index without people.
  const MovieCreditIndex.empty() : this._(const {}, const {});

  /// Builds the index straight from the unfiltered `/credit` payload.
  ///
  /// A large library has hundreds of thousands of rows, so only the ids and
  /// names are kept.
  factory MovieCreditIndex.fromJson(List<dynamic> json) {
    final byTmdbId = <int, Set<int>>{};
    final byName = <String, Set<int>>{};
    final nameKeys = <String, String>{};
    for (final row in json.whereType<Map<dynamic, dynamic>>()) {
      final metadataId = positiveId(row['movieMetadataId']);
      final name = creditText(row['personName']);
      if (metadataId == null || name == null) continue;
      final key = nameKeys.putIfAbsent(name, () => personNameKey(name));
      byName.putIfAbsent(key, () => {}).add(metadataId);
      final tmdbId = positiveId(row['personTmdbId']);
      if (tmdbId != null) {
        byTmdbId.putIfAbsent(tmdbId, () => {}).add(metadataId);
      }
    }
    return MovieCreditIndex._(byTmdbId, byName);
  }

  /// Metadata ids of the movies [person] is credited in.
  ///
  /// The TMDB id tells namesakes apart, so the name is only used without it.
  Set<int> metadataIdsOf(PersonQuery person) =>
      (person.tmdbId != null
          ? _byTmdbId[person.tmdbId]
          : _byName[personNameKey(person.name)]) ??
      const {};
}

/// Cast of the series in the library, as far as it has been looked up.
class SeriesCastIndex extends Equatable {
  /// Name keys (see [personNameKey]) of the cast, by TVDB id.
  final Map<int, Set<String>> castByTvdbId;

  /// Number of series in the library.
  final int total;

  /// Number of series whose cast could not be fetched.
  final int failed;

  /// Whether the lookup ended, with or without failures.
  final bool isComplete;

  /// Whether this platform can look up the cast of a series at all.
  final bool isSupported;

  /// Creates a [SeriesCastIndex].
  const SeriesCastIndex({
    required this.castByTvdbId,
    required this.total,
    this.failed = 0,
    this.isComplete = false,
    this.isSupported = true,
  });

  /// Creates the index of a platform that cannot look up series casts.
  const SeriesCastIndex.unsupported({required int total})
    : this(
        castByTvdbId: const {},
        total: total,
        isComplete: true,
        isSupported: false,
      );

  /// Whether [person] is in the cast of the series identified by [tvdbId].
  bool features(PersonQuery person, int tvdbId) =>
      castByTvdbId[tvdbId]?.contains(personNameKey(person.name)) ?? false;

  @override
  List<Object?> get props => [
    castByTvdbId,
    total,
    failed,
    isComplete,
    isSupported,
  ];
}
