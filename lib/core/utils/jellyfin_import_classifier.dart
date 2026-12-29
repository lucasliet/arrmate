import '../../domain/models/models.dart';

/// Items of one library page, sorted by what the import can do with them.
class JellyfinImportBatch {
  /// Items that can be imported.
  final List<JellyfinImportCandidate> candidates;

  /// Items left out, with the reason.
  final List<JellyfinExcludedItem> excluded;

  /// Number of items the catalog already has.
  final int existingCount;

  /// Creates a batch.
  const JellyfinImportBatch({
    required this.candidates,
    required this.excluded,
    required this.existingCount,
  });
}

/// Splits Jellyfin items into importable, already added and left out.
///
/// Keeps the ids seen in earlier pages, so a title that Jellyfin lists twice
/// becomes a candidate only once.
class JellyfinImportClassifier {
  /// Kind of item being classified.
  final JellyfinImportType type;

  final Set<ExternalId> _catalogIds;
  final Set<ExternalId> _candidateIds = {};
  final Set<ExternalId> _repairableIds;

  /// Creates a classifier that compares items with [catalogIds].
  JellyfinImportClassifier({
    required this.type,
    required Set<ExternalId> catalogIds,
    Set<ExternalId> repairableIds = const {},
  }) : _catalogIds = catalogIds,
       _repairableIds = repairableIds;

  /// Classifies [items], keeping their order.
  JellyfinImportBatch classify(List<JellyfinItem> items) {
    final candidates = <JellyfinImportCandidate>[];
    final excluded = <JellyfinExcludedItem>[];
    var existingCount = 0;
    for (final item in items) {
      final ids = _compatibleIds(item);
      if (ids.any(_catalogIds.contains)) {
        existingCount++;
        continue;
      }
      final reason = _exclusionReason(item, ids);
      if (reason != null) {
        excluded.add(JellyfinExcludedItem(item: item, reason: reason));
        continue;
      }
      _candidateIds.addAll(ids);
      candidates.add(
        JellyfinImportCandidate(
          item: item,
          ids: ids,
          repair: ids.any(_repairableIds.contains),
        ),
      );
    }
    return JellyfinImportBatch(
      candidates: candidates,
      excluded: excluded,
      existingCount: existingCount,
    );
  }

  List<ExternalId> _compatibleIds(JellyfinItem item) => type.providers
      .map(
        (provider) =>
            ExternalId.tryParse(provider, item.providerIds[provider.name]),
      )
      .nonNulls
      .toList();

  JellyfinExclusionReason? _exclusionReason(
    JellyfinItem item,
    List<ExternalId> ids,
  ) {
    if (item.providerIds.isEmpty) return JellyfinExclusionReason.noExternalId;
    if (ids.isEmpty) return JellyfinExclusionReason.noCompatibleId;
    if (ids.any(_candidateIds.contains)) {
      return JellyfinExclusionReason.duplicate;
    }
    return null;
  }
}
