import 'package:equatable/equatable.dart';

import '../instance/instance.dart';
import 'jellyfin_item.dart';

/// Metadata source whose ids identify the same title across servers.
enum ExternalIdProvider {
  /// The Movie Database.
  tmdb('TMDB'),

  /// Internet Movie Database.
  imdb('IMDb'),

  /// TheTVDB.
  tvdb('TVDB');

  /// Product name shown next to an id.
  final String label;

  const ExternalIdProvider(this.label);
}

/// A valid id of a title in an [ExternalIdProvider].
class ExternalId extends Equatable {
  /// Source that issued the id.
  final ExternalIdProvider provider;

  /// Normalized id (`603`, `tt0133093`).
  final String value;

  const ExternalId._(this.provider, this.value);

  static final _imdbPattern = RegExp(r'^tt\d{5,}$');

  /// Reads [raw] as an id of [provider], or returns `null` when it is missing
  /// or is not a valid id.
  static ExternalId? tryParse(ExternalIdProvider provider, Object? raw) {
    final text = raw?.toString().trim().toLowerCase() ?? '';
    if (provider == ExternalIdProvider.imdb) {
      return _imdbPattern.hasMatch(text) ? ExternalId._(provider, text) : null;
    }
    final number = int.tryParse(text) ?? 0;
    return number > 0 ? ExternalId._(provider, '$number') : null;
  }

  /// Term that makes a Radarr or Sonarr lookup search by this id.
  String get lookupTerm => '${provider.name}:$value';

  /// Text shown to the user (`TMDB 603`).
  String get label => '${provider.label} $value';

  @override
  List<Object?> get props => [provider, value];
}

/// Kind of library item imported from Jellyfin.
enum JellyfinImportType {
  /// Movies, added to Radarr.
  movie('Movie', InstanceType.radarr, [
    ExternalIdProvider.tmdb,
    ExternalIdProvider.imdb,
  ]),

  /// Series, added to Sonarr.
  series('Series', InstanceType.sonarr, [
    ExternalIdProvider.tvdb,
    ExternalIdProvider.imdb,
    ExternalIdProvider.tmdb,
  ]);

  /// Item type name in the Jellyfin API.
  final String jellyfinItemType;

  /// Service that receives the imported items.
  final InstanceType target;

  /// Ids the [target] can look up, the most reliable first.
  final List<ExternalIdProvider> providers;

  const JellyfinImportType(this.jellyfinItemType, this.target, this.providers);
}

/// One page of a Jellyfin library listing.
class JellyfinItemPage {
  /// Items of the page, in server order.
  final List<JellyfinItem> items;

  /// Number of items in the whole listing.
  final int totalCount;

  /// Creates a page.
  const JellyfinItemPage({required this.items, required this.totalCount});
}

/// A Jellyfin item that can be added to Radarr or Sonarr.
class JellyfinImportCandidate extends Equatable {
  /// The library item.
  final JellyfinItem item;

  /// Ids the target can look up, the most reliable first.
  final List<ExternalId> ids;

  /// Creates a candidate.
  const JellyfinImportCandidate({
    required this.item,
    required this.ids,
    this.episodePaths = const [],
  });

  /// All physical episode paths obtained from the source series.
  final List<String> episodePaths;

  /// Jellyfin id of the item.
  String get id => item.id;

  @override
  List<Object?> get props => [item, ids, episodePaths];
}

/// Why a Jellyfin item cannot be imported.
enum JellyfinExclusionReason {
  /// Jellyfin holds no external id for the item.
  noExternalId,

  /// The item has external ids, but none the target can look up.
  noCompatibleId,

  /// Another item of the library carries the same id.
  duplicate,
}

/// A Jellyfin item left out of the import.
class JellyfinExcludedItem extends Equatable {
  /// The library item.
  final JellyfinItem item;

  /// Why it was left out.
  final JellyfinExclusionReason reason;

  /// Creates an excluded item.
  const JellyfinExcludedItem({required this.item, required this.reason});

  @override
  List<Object?> get props => [item, reason];
}

/// Optional root-prefix mapping for one source and destination pair.
typedef JellyfinRootMapping = ({String sourceRoot, String targetRoot});

/// Settings applied to every item of an import.
class JellyfinImportOptions extends Equatable {
  /// Quality profile of the added items.
  final int qualityProfileId;

  /// Root folder of the added items.
  final String rootFolderPath;

  /// Whether the added items are monitored.
  final bool monitored;

  /// Explicit fallback for mounts with different paths.
  final JellyfinRootMapping? rootMapping;

  /// Creates import options.
  const JellyfinImportOptions({
    required this.qualityProfileId,
    required this.rootFolderPath,
    this.monitored = false,
    this.rootMapping,
  });

  /// Applies the saved mapping while retaining the choices of this run.
  JellyfinImportOptions withRootMapping(JellyfinRootMapping? mapping) =>
      JellyfinImportOptions(
        qualityProfileId: qualityProfileId,
        rootFolderPath: rootFolderPath,
        monitored: monitored,
        rootMapping: mapping,
      );

  @override
  List<Object?> get props => [
    qualityProfileId,
    rootFolderPath,
    monitored,
    rootMapping,
  ];
}

/// How sending one item ended without an error.
enum JellyfinImportOutcome {
  /// The item was added to the catalog.
  added,

  /// The catalog already had the item, so nothing was sent.
  alreadyInCatalog,
}

/// Raised when Radarr or Sonarr finds no title for the ids of an item.
class JellyfinImportNotFoundException implements Exception {
  /// Creates the exception.
  const JellyfinImportNotFoundException();

  @override
  String toString() => 'No title matches the external ids of the item';
}

/// Raised when the folder of an item already belongs to another title.
///
/// Usually the file in the folder is not the title Radarr or Sonarr expects,
/// or Jellyfin matched it to the wrong one.
class JellyfinFolderInUseException implements Exception {
  /// Title, with the year when known, that owns the folder in the catalog.
  final String catalogTitle;

  /// Creates the exception.
  const JellyfinFolderInUseException(this.catalogTitle);

  @override
  String toString() => 'The folder already belongs to "$catalogTitle"';
}

/// The server could not safely associate all source files.
enum JellyfinLinkFailure implements Exception {
  invalidPath,

  /// Jellyfin lists the series but no episode file in it.
  noMediaFiles,
  multipleVersions,
  inaccessible,
  mappingUnavailable,
  conflictingPath,
  unverified,
}
