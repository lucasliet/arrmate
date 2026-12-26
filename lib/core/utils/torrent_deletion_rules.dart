import 'package:equatable/equatable.dart';

import '../../domain/models/models.dart';
import '../services/purge_service.dart';

/// Pure plan for bulk-deleting torrents with their files on disk.
///
/// Mirrors `BatchActionsHandler.deleteTorrentsWithFiles`:
/// - checks [isBelowSeedingThreshold] regardless of torrent status;
/// - always deletes files (`deleteFiles == true`).
class TorrentBulkDeletePlan extends Equatable {
  /// All matched torrents eligible for deletion.
  final List<Torrent> torrents;

  /// Subset of [torrents] whose seeding time is below the configured minimum.
  final List<Torrent> belowThreshold;

  /// Configured minimum seeding threshold in days.
  final int minimumSeedingDays;

  /// Whether files on disk will be removed. Always `true` for bulk delete.
  final bool deleteFiles;

  const TorrentBulkDeletePlan({
    required this.torrents,
    required this.belowThreshold,
    required this.minimumSeedingDays,
    this.deleteFiles = true,
  });

  /// Whether a seeding warning / `seedingAction` choice is required.
  bool get requiresSeedingAction => belowThreshold.isNotEmpty;

  /// Normalized lowercased hashes of [belowThreshold] torrents.
  Set<String> get belowThresholdHashes => {
    for (final torrent in belowThreshold) torrent.hash.toLowerCase(),
  };

  @override
  List<Object?> get props => [
    torrents,
    belowThreshold,
    minimumSeedingDays,
    deleteFiles,
  ];
}

/// Computes the bulk-deletion plan for [torrents] under [minimumSeedingDays].
///
/// Applies [isBelowSeedingThreshold] to every torrent regardless of status,
/// matching the UI bulk-delete flow.
TorrentBulkDeletePlan planTorrentBulkDelete(
  List<Torrent> torrents, {
  required int minimumSeedingDays,
}) {
  final minimumSeconds = minimumSeedingDays * 86400;
  final belowThreshold = torrents
      .where((torrent) => isBelowSeedingThreshold(torrent, minimumSeconds))
      .toList(growable: false);
  return TorrentBulkDeletePlan(
    torrents: List<Torrent>.unmodifiable(torrents),
    belowThreshold: List<Torrent>.unmodifiable(belowThreshold),
    minimumSeedingDays: minimumSeedingDays,
    deleteFiles: true,
  );
}

/// Resolves which [torrents] will actually be deleted after applying [action]
/// against a frozen [belowThresholdHashes] set.
///
/// Freezing [belowThresholdHashes] at preview/step-1 time guarantees that a
/// torrent cannot cross the seeding threshold between confirmation and
/// execution.
List<Torrent> resolveTorrentBulkDeleteTargets(
  List<Torrent> torrents, {
  required Set<String> belowThresholdHashes,
  required SeedingAction action,
}) {
  switch (action) {
    case SeedingAction.cancel:
      return const [];
    case SeedingAction.deleteAll:
      return List<Torrent>.unmodifiable(torrents);
    case SeedingAction.keepBelowThreshold:
      final normalized = {
        for (final hash in belowThresholdHashes) hash.toLowerCase(),
      };
      return List<Torrent>.unmodifiable(
        torrents.where(
          (torrent) => !normalized.contains(torrent.hash.toLowerCase()),
        ),
      );
  }
}

/// Pure plan for removing a single torrent from qBittorrent.
///
/// Mirrors `TorrentDetailsSheet._confirmDelete`:
/// - warns only when `torrent.status.isSeeding && torrent.seedingTime < minimum`;
/// - [deleteFiles] is chosen explicitly.
class SingleTorrentRemovePlan extends Equatable {
  final Torrent torrent;
  final bool deleteFiles;
  final bool needsSeedingWarning;
  final int minimumSeedingDays;

  const SingleTorrentRemovePlan({
    required this.torrent,
    required this.deleteFiles,
    required this.needsSeedingWarning,
    required this.minimumSeedingDays,
  });

  @override
  List<Object?> get props => [
    torrent,
    deleteFiles,
    needsSeedingWarning,
    minimumSeedingDays,
  ];
}

/// Whether removing a single [torrent] should show the seeding-time warning.
///
/// Unlike bulk deletion, single-torrent removal only warns while the torrent
/// is in a seeding state (`status.isSeeding`) and below [minimumSeedingDays].
bool singleTorrentNeedsSeedingWarning(
  Torrent torrent, {
  required int minimumSeedingDays,
}) {
  final minimumSeconds = minimumSeedingDays * 86400;
  return minimumSeconds > 0 &&
      torrent.status.isSeeding &&
      torrent.seedingTime < minimumSeconds;
}

/// Computes the single-torrent removal plan for [torrent].
SingleTorrentRemovePlan planSingleTorrentRemove(
  Torrent torrent, {
  required bool deleteFiles,
  required int minimumSeedingDays,
}) {
  return SingleTorrentRemovePlan(
    torrent: torrent,
    deleteFiles: deleteFiles,
    needsSeedingWarning: singleTorrentNeedsSeedingWarning(
      torrent,
      minimumSeedingDays: minimumSeedingDays,
    ),
    minimumSeedingDays: minimumSeedingDays,
  );
}

/// Pure plan for removing one item from the Radarr/Sonarr activity queue.
///
/// Mirrors `QueueItemSheet._handleRemove`: no seeding check is performed and
/// all three removal flags are explicit.
class QueueItemRemovePlan extends Equatable {
  final QueueItem item;
  final bool removeFromClient;
  final bool blocklist;
  final bool skipRedownload;

  const QueueItemRemovePlan({
    required this.item,
    required this.removeFromClient,
    required this.blocklist,
    required this.skipRedownload,
  });

  @override
  List<Object?> get props => [
    item,
    removeFromClient,
    blocklist,
    skipRedownload,
  ];
}

/// Computes the removal plan for a queue [item] with explicit flags.
QueueItemRemovePlan planQueueItemRemove(
  QueueItem item, {
  required bool removeFromClient,
  required bool blocklist,
  required bool skipRedownload,
}) {
  return QueueItemRemovePlan(
    item: item,
    removeFromClient: removeFromClient,
    blocklist: blocklist,
    skipRedownload: skipRedownload,
  );
}
