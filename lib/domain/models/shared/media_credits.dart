import 'package:equatable/equatable.dart';

/// A person credited in a movie or series, either cast or crew.
class MediaCredit extends Equatable {
  /// Name of the person.
  final String name;

  /// Character played (cast) or job held (crew), when known.
  final String? role;

  /// Absolute URL of the headshot, when the person has one.
  final String? imageUrl;

  /// TMDB id of the person. Only Radarr sources report it.
  final int? tmdbId;

  /// Creates a [MediaCredit].
  const MediaCredit({
    required this.name,
    this.role,
    this.imageUrl,
    this.tmdbId,
  });

  @override
  List<Object?> get props => [name, role, imageUrl, tmdbId];
}

/// One credit row as Radarr and its metadata server report it, before the
/// jobs of a person are merged into a [MediaCredit].
class CreditEntry extends Equatable {
  /// Name of the person.
  final String name;

  /// TMDB id of the person, when known.
  final int? personTmdbId;

  /// Whether the person acts in the title, as opposed to working on it.
  final bool isCast;

  /// Character played, for cast.
  final String? character;

  /// Department the person works in, for crew.
  final String? department;

  /// Job held, for crew.
  final String? job;

  /// Billing order, when known.
  final int? order;

  /// Absolute URL of the headshot thumbnail, when the person has one.
  final String? imageUrl;

  /// Radarr's id of the movie metadata row the credit belongs to.
  ///
  /// This is not the library id of the movie.
  final int? movieMetadataId;

  /// Creates a [CreditEntry].
  const CreditEntry({
    required this.name,
    required this.isCast,
    this.personTmdbId,
    this.character,
    this.department,
    this.job,
    this.order,
    this.imageUrl,
    this.movieMetadataId,
  });

  /// Reads an entry of Radarr's `/credit` endpoint, or `null` when it has no
  /// person name.
  static CreditEntry? fromRadarrJson(Map<String, dynamic> json) {
    final name = creditText(json['personName']);
    if (name == null) return null;
    return CreditEntry(
      name: name,
      isCast: json['type'] == 'cast',
      personTmdbId: positiveId(json['personTmdbId']),
      character: creditText(json['character']),
      department: creditText(json['department']),
      job: creditText(json['job']),
      order: (json['order'] as num?)?.toInt(),
      imageUrl: _remoteHeadshot(json['images']),
      movieMetadataId: positiveId(json['movieMetadataId']),
    );
  }

  static String? _remoteHeadshot(Object? images) {
    if (images is! List) return null;
    for (final image in images.whereType<Map<dynamic, dynamic>>()) {
      final url = creditText(image['remoteUrl']);
      if (url != null) return tmdbThumbnail(url);
    }
    return null;
  }

  @override
  List<Object?> get props => [
    name,
    personTmdbId,
    isCast,
    character,
    department,
    job,
    order,
    imageUrl,
    movieMetadataId,
  ];
}

/// Titles, cast and crew of a movie or series.
///
/// Comes from the public metadata servers Radarr and Sonarr use themselves,
/// or from Radarr when the movie is already in the library.
class MediaPreviewDetails extends Equatable {
  /// Most cast members kept by [MediaPreviewDetails.fromCredits].
  static const maxCast = 20;

  /// Most crew members kept by [MediaPreviewDetails.fromCredits].
  static const maxCrew = 10;

  static const _crewDepartmentPriority = ['Directing', 'Writing', 'Production'];

  /// Title in the original language, when the server reports one.
  final String? originalTitle;

  /// English title, when the server reports one.
  final String? englishTitle;

  /// Main cast, in billing order.
  final List<MediaCredit> cast;

  /// Main crew, directors and writers first.
  final List<MediaCredit> crew;

  /// Creates a [MediaPreviewDetails].
  const MediaPreviewDetails({
    this.originalTitle,
    this.englishTitle,
    this.cast = const [],
    this.crew = const [],
  });

  /// Picks the main cast and crew out of raw [credits].
  factory MediaPreviewDetails.fromCredits(
    Iterable<CreditEntry> credits, {
    String? originalTitle,
    String? englishTitle,
  }) {
    final sorted = _sortedByOrder(credits);
    return MediaPreviewDetails(
      originalTitle: originalTitle,
      englishTitle: englishTitle,
      cast: sorted
          .where((entry) => entry.isCast)
          .take(maxCast)
          .map(
            (entry) => MediaCredit(
              name: entry.name,
              role: entry.character,
              imageUrl: entry.imageUrl,
              tmdbId: entry.personTmdbId,
            ),
          )
          .toList(),
      crew: _mergeCrew(sorted.where((entry) => !entry.isCast).toList()),
    );
  }

  /// Merges the jobs of each person into one credit and puts directors and
  /// writers first, since those are the names people recognize a title by.
  ///
  /// The TMDB id tells namesakes apart; the name is only used without it.
  static List<MediaCredit> _mergeCrew(List<CreditEntry> entries) {
    int priority(CreditEntry entry) {
      final index = _crewDepartmentPriority.indexOf(entry.department ?? '');
      return index < 0 ? _crewDepartmentPriority.length : index;
    }

    final byPerson = <Object, List<CreditEntry>>{};
    for (var p = 0; p <= _crewDepartmentPriority.length; p++) {
      for (final entry in entries.where((entry) => priority(entry) == p)) {
        byPerson
            .putIfAbsent(entry.personTmdbId ?? entry.name, () => [])
            .add(entry);
      }
    }
    return byPerson.values.take(maxCrew).map((credits) {
      final jobs = credits.map((entry) => entry.job).nonNulls.toSet();
      return MediaCredit(
        name: credits.first.name,
        role: jobs.isEmpty ? null : jobs.join(', '),
        imageUrl: credits.map((entry) => entry.imageUrl).nonNulls.firstOrNull,
        tmdbId: credits.first.personTmdbId,
      );
    }).toList();
  }

  static List<CreditEntry> _sortedByOrder(Iterable<CreditEntry> credits) {
    // List.sort is not stable; the index keeps the server order on ties.
    final indexed = credits.indexed.toList();
    int order(CreditEntry entry) => entry.order ?? indexed.length;
    indexed.sort((a, b) {
      final byOrder = order(a.$2).compareTo(order(b.$2));
      return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  @override
  List<Object?> get props => [originalTitle, englishTitle, cast, crew];
}

/// Asks TMDB for a thumbnail instead of the full-size original at [url].
String tmdbThumbnail(String url) =>
    url.replaceFirst('/t/p/original/', '/t/p/w185/');

/// Returns the trimmed text of [raw], or `null` when there is none.
String? creditText(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Returns [raw] when it is a usable id: servers send `0` for "unknown".
int? positiveId(Object? raw) => raw is int && raw > 0 ? raw : null;
