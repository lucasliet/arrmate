import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/semantics_identifiers.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../../core/network/api_error.dart';
import '../../../core/services/purge_service.dart';
import '../../../core/utils/torrent_deletion_rules.dart';
import '../../../domain/models/models.dart';
import '../../../domain/repositories/movie_repository.dart';
import '../../../domain/repositories/series_repository.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../l10n/error_messages.dart';
import '../../l10n/shared_labels.dart';
import '../../providers/data_providers.dart';
import '../../providers/instances_provider.dart';
import '../../providers/notifications_provider.dart';
import '../../providers/settings_provider.dart';
import '../../screens/activity/providers/qbittorrent_provider.dart';
import '../../screens/movies/providers/movies_provider.dart';
import '../../screens/series/providers/series_provider.dart';
import '../../widgets/app_alert_dialog.dart';
import 'seeding_warning_dialog.dart';
import 'operation_progress_dialog.dart';

/// Result of a batch action, carrying a user-facing summary message and
/// whether the catalog list should be refreshed.
class BatchActionResult {
  final String message;
  final bool refreshCatalog;

  /// Whether the action changed nothing, so the caller keeps the selection
  /// for another attempt instead of making the user pick everything again.
  final bool keepSelection;

  /// Only items that were never attempted may remain selected for a new action.
  /// Null retains the original selection-clearing behavior for other actions.
  final Set<int>? unattemptedIds;

  const BatchActionResult({
    required this.message,
    this.refreshCatalog = false,
    this.keepSelection = false,
    this.unattemptedIds,
  });
}

/// Orchestrates the three batch operations (Delete, Delete files, Purge) for
/// the movies and series home screens, plus the bulk delete of the torrent
/// list.
///
/// Each method shows the appropriate confirmation dialog (and the seeding
/// warning dialog for Purge), runs the operation with a progress dialog, and
/// returns a [BatchActionResult] for the caller to show in a snackbar. Returns
/// `null` when the user cancels.
class BatchActionsHandler {
  final WidgetRef _ref;

  final Map<int, String> itemTitles;

  BatchActionsHandler(this._ref, {this.itemTitles = const {}});

  Set<int> _unattempted(OperationProgressLedger ledger, List<int> ids) => {
    for (final index in ledger.unattemptedIndices) ids[index],
  };

  /// Batch-deletes movies from Radarr.
  ///
  /// When [deleteFiles] is true the on-disk files are removed too. The
  /// catalog list is refreshed on success.
  Future<BatchActionResult?> deleteMovies(
    BuildContext context,
    List<int> movieIds, {
    required bool deleteFiles,
  }) async {
    final l10n = context.l10n;
    final initialRepository = _ref.read(movieRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: l10n.sharedNoRadarrInstance);
    }
    final origin = _ref.read(currentRadarrInstanceProvider);
    bool sameTarget() =>
        (origin?.sameConfiguredTarget(
              _ref.read(currentRadarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(movieRepositoryProvider) != null;
    MovieRepository repository() {
      if (origin == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(movieRepositoryProvider)!;
    }

    final navigator = Navigator.of(context);
    // Catalog identity from the original selection. No identity, no retry.
    final original = {
      if (origin != null && !deleteFiles)
        for (final item in _ref.read(moviesProvider).asData?.value ?? <Movie>[])
          item.id: item.tmdbId,
    };
    final options = await _confirmDeletion(
      context,
      title: l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
      content: deleteFiles
          ? l10n.sharedBatchDeleteMoviesWithFiles
          : l10n.sharedBatchDeleteMoviesKeepFiles,
    );
    if (options == null || !context.mounted) return null;
    final ledger = OperationProgressLedger(_movieLabels(movieIds));
    var targets = List<int>.of(movieIds);
    var count = 0;
    while (context.mounted) {
      final progress = OperationProgressDialog.show(
        navigator,
        title: l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
        ledger: ledger,
      );
      int? failed;
      Object? error;
      for (var i = 0; i < targets.length; i++) {
        final progressIndex = movieIds.indexOf(targets[i]);
        progress.start(progressIndex);
        if (!context.mounted) {
          progress.close();
          return null;
        }
        try {
          if (origin != null && !sameTarget()) {
            throw StateError(l10n.operationTargetChanged);
          }
          await repository().deleteMovie(
            targets[i],
            deleteFiles: deleteFiles,
            addExclusion: options.addExclusion,
          );
          count++;
          progress.finish(progressIndex);
        } catch (e) {
          failed = targets[i];
          error = e;
          progress.finish(progressIndex, succeeded: false);
          break;
        }
      }
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(moviesProvider);
      final message = error == null
          ? deleteFiles
                ? l10n.sharedBatchDeletedMoviesAndFiles(count)
                : l10n.sharedBatchDeletedMovies(count)
          : l10n.sharedBatchDeleteMoviesPartial(
              count,
              movieIds.length,
              describeError(error, l10n),
            );
      // Only the single catalog deletion (without media or exclusion side
      // effects) can be safely checked by reading the surviving catalog item.
      final eligible =
          failed != null &&
          origin != null &&
          original.containsKey(failed) &&
          !deleteFiles &&
          !options.addExclusion;
      final retry = await progress.showResult(
        message,
        retryFailed: eligible,
        manualVerification: failed != null && !eligible,
      );
      if (!retry || failed == null || !context.mounted) {
        return BatchActionResult(
          message: message,
          refreshCatalog: count > 0,
          unattemptedIds: context.mounted && sameTarget()
              ? _unattempted(ledger, movieIds)
              : const {},
        );
      }
      try {
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
            l10n.operationRetryBlocked,
            originalIds: movieIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final current = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getMovie(failed!),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            current.id != failed ||
            current.tmdbId != original[failed]) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
            l10n.operationRetryBlocked,
            originalIds: movieIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final confirmed = await _confirm(
          context,
          title: l10n.sharedBatchDeleteMoviesTitle(1),
          content:
              '${l10n.sharedBatchDeleteMoviesKeepFiles}\n\n${ledger.labels[movieIds.indexOf(failed)]}',
        );
        if (!context.mounted) return null;
        if (confirmed != true) {
          return BatchActionResult(
            message: message,
            refreshCatalog: count > 0,
            unattemptedIds: context.mounted && sameTarget()
                ? _unattempted(ledger, movieIds)
                : const {},
          );
        }
        // Confirmations await user input: check target and item again.
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
            l10n.operationRetryBlocked,
            originalIds: movieIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final rechecked = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getMovie(failed!),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            rechecked.id != failed ||
            rechecked.tmdbId != original[failed]) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
            l10n.operationRetryBlocked,
            originalIds: movieIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        targets = [failed];
      } on NotFoundError {
        // An item-endpoint 404 alone is not proof of removal (for example, a
        // proxy may return 404). Confirm against a fresh, successful catalog
        // read on the same target, also checking for re-added external IDs.
        if (!context.mounted) return null;
        return _confirmCatalogAbsence(
          context,
          navigator,
          l10n,
          ledger: ledger,
          title: l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
          verifiedIndex: movieIds.indexOf(failed),
          originalIds: movieIds,
          sameTarget: sameTarget,
          refresh: () => _ref.invalidate(moviesProvider),
          isAbsent: () async {
            final catalog = await repository().getMovies();
            return !catalog.any(
              (item) => item.id == failed || item.tmdbId == original[failed],
            );
          },
        );
      } catch (_) {
        return _showRetryOutcome(
          context,
          navigator,
          ledger,
          l10n.sharedBatchDeleteMoviesTitle(movieIds.length),
          l10n.operationRetryBlocked,
          originalIds: movieIds,
          targetAvailable: () => sameTarget(),
          manualVerification: true,
        );
      }
    }
    return null;
  }

  /// Batch-deletes only the media files of the selected movies, keeping them in
  /// the catalog.
  Future<BatchActionResult?> deleteMovieFiles(
    BuildContext context,
    List<int> movieIds,
  ) async {
    final initialRepository = _ref.read(movieRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: context.l10n.sharedNoRadarrInstance);
    }
    final origin = _ref.read(currentRadarrInstanceProvider);
    bool sameTarget() =>
        (origin?.sameConfiguredTarget(
              _ref.read(currentRadarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(movieRepositoryProvider) != null;
    MovieRepository repository() {
      if (origin == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(movieRepositoryProvider)!;
    }

    return _deleteFilesWithRetry(
      context,
      ids: movieIds,
      requireTarget: origin != null,
      targetAvailable: () => sameTarget(),
      identity: (id) async => (await repository().getMovie(id)).tmdbId,
      readFiles: (id) => repository().getMovieFiles(id),
      deleteAll: (id) => repository().deleteMovieFiles(id),
      deleteOne: (id) => repository().deleteMovieFile(id),
      labels: _movieLabels,
      title: context.l10n.sharedBatchDeleteMovieFilesTitle,
      content: context.l10n.sharedBatchDeleteMovieFilesContent,
      invalidate: () => _ref.invalidate(moviesProvider),
    );
  }

  /// Batch-purges movies: catalog + files + source torrents, with seeding-time
  /// warning when applicable.
  Future<BatchActionResult?> purgeMovies(
    BuildContext context,
    List<int> movieIds,
  ) async {
    final l10n = context.l10n;
    final purgeService = _ref.read(purgeServiceProvider);
    final minimumSeedingDays = _ref.read(settingsProvider).minimumSeedingDays;
    final navigator = Navigator.of(context);

    final confirmed = await _confirm(
      context,
      title: l10n.sharedBatchPurgeMoviesTitle(movieIds.length),
      content: l10n.sharedBatchPurgeMoviesContent,
    );
    if (confirmed != true) return null;

    if (!context.mounted) return null;
    SeedingAction? action;
    try {
      action = await resolveSeedingAction(
        context: context,
        minimumSeedingDays: minimumSeedingDays,
        preview: (seconds) async {
          final previews = await Future.wait(
            movieIds.map(
              (id) =>
                  purgeService.previewMovie(id, minimumSeedingSeconds: seconds),
            ),
          );
          final all = <Torrent>[];
          final crossSeedCandidates = <Torrent>[];
          final below = <Torrent>[];
          for (final p in previews) {
            all.addAll(p.torrentsToDelete);
            crossSeedCandidates.addAll(p.crossSeedCandidates);
            below.addAll(p.belowThreshold);
          }
          return PurgePreview(
            torrentsToDelete: all,
            crossSeedCandidates: crossSeedCandidates,
            belowThreshold: below,
            qbittorrentSkipped: previews.any((p) => p.qbittorrentSkipped),
          );
        },
      );
    } catch (e) {
      return BatchActionResult(
        message: l10n.sharedBatchPreviewFailed(describeError(e, l10n)),
      );
    }

    if (action == null || action == SeedingAction.cancel) return null;
    if (!context.mounted) return null;
    final Set<String> approvedCrossSeedHashes;
    try {
      approvedCrossSeedHashes = await _resolveCrossSeedApprovals(
        context,
        () => Future.wait(
          movieIds.map(
            (id) => purgeService.previewMovie(
              id,
              minimumSeedingSeconds: minimumSeedingDays * 86400,
            ),
          ),
        ),
        action: action,
        minimumSeedingSeconds: minimumSeedingDays * 86400,
      );
    } catch (e) {
      return BatchActionResult(
        message: l10n.sharedBatchPreviewCrossSeedsFailed(
          describeError(e, l10n),
        ),
      );
    }
    if (!context.mounted) return null;
    final progress = OperationProgressDialog.show(
      navigator,
      title: l10n.sharedBatchPurgeMoviesTitle(movieIds.length),
      labels: _movieLabels(movieIds),
    );

    try {
      final result = await purgeService.purgeMovies(
        movieIds,
        action: action,
        minimumSeedingSeconds: minimumSeedingDays * 86400,
        approvedCrossSeedHashes: approvedCrossSeedHashes,
        onProgress: (index, succeeded) {
          if (succeeded == null) {
            progress.start(index);
          } else {
            progress.finish(index, succeeded: succeeded);
          }
        },
      );
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(moviesProvider);
      _ref.read(notificationActionsProvider.notifier).refresh();
      return _showResult(
        progress,
        BatchActionResult(
          message: _purgeMessage(
            l10n,
            result,
            total: movieIds.length,
            purgedLabel: l10n.sharedBatchPurgedMovies(movieIds.length),
          ),
          refreshCatalog: true,
        ),
      );
    } catch (e) {
      // Catalog entries may be gone already, so the list must not keep them.
      _ref.invalidate(moviesProvider);
      if (!context.mounted) {
        progress.close();
        return null;
      }
      return _showResult(
        progress,
        BatchActionResult(
          message: l10n.sharedBatchPurgeFailed(describeError(e, l10n)),
          refreshCatalog: true,
        ),
      );
    }
  }

  /// The snackbar text of a batch purge of [total] items.
  ///
  /// Names what failed when only some items went through, and the cause alone
  /// when none did. [purgedLabel] opens the summary of a purge with no failure.
  String _purgeMessage(
    AppLocalizations l10n,
    PurgeResult result, {
    required int total,
    required String purgedLabel,
  }) {
    if (result.failures.isEmpty) {
      return result.localizedSummary(l10n, label: purgedLabel);
    }
    final error = describeError(result.failures.first.error, l10n);
    final purged = total - result.failures.length;
    if (purged <= 0) return l10n.sharedBatchPurgeFailed(error);
    return result.localizedSummary(
      l10n,
      label: l10n.sharedBatchPurgePartial(purged, total, error),
    );
  }

  /// Batch-sets the monitored flag of the selected movies. Non-destructive,
  /// so no confirmation dialog is shown.
  Future<BatchActionResult?> setMoviesMonitored(
    BuildContext context,
    List<Movie> movies, {
    required bool monitored,
  }) async {
    final l10n = context.l10n;
    final initialRepository = _ref.read(movieRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: l10n.sharedNoRadarrInstance);
    }
    final instance = _ref.read(currentRadarrInstanceProvider);
    bool sameTarget() =>
        (instance?.sameConfiguredTarget(
              _ref.read(currentRadarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(movieRepositoryProvider) != null;
    MovieRepository repository() {
      if (instance == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(movieRepositoryProvider)!;
    }

    final navigator = Navigator.of(context);
    final ledger = OperationProgressLedger(
      movies.map((item) => item.title).toList(),
    );
    var targets = List<Movie>.of(movies);
    var updated = 0;
    while (context.mounted) {
      final progress = OperationProgressDialog.show(
        navigator,
        title: monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
        ledger: ledger,
      );
      Movie? failed;
      Object? error;
      for (var index = 0; index < targets.length; index++) {
        final item = targets[index];
        final progressIndex = movies.indexWhere(
          (original) => original.id == item.id,
        );
        progress.start(progressIndex);
        try {
          if (instance != null && !sameTarget()) {
            throw StateError(l10n.operationTargetChanged);
          }
          await repository().updateMovie(item.copyWith(monitored: monitored));
          updated++;
          progress.finish(progressIndex);
        } catch (e) {
          failed = item;
          error = e;
          progress.finish(progressIndex, succeeded: false);
          break;
        }
      }
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(moviesProvider);
      final message = error == null
          ? monitored
                ? l10n.sharedBatchMonitoredMovies(updated)
                : l10n.sharedBatchUnmonitoredMovies(updated)
          : l10n.sharedBatchUpdateMoviesPartial(
              updated,
              movies.length,
              describeError(error, l10n),
            );
      final retry = await progress.showResult(
        message,
        retryFailed: failed != null && instance != null,
        manualVerification: failed != null && instance == null,
      );
      if (!retry || failed == null || !context.mounted) {
        return BatchActionResult(
          message: message,
          refreshCatalog: updated > 0,
          unattemptedIds: context.mounted && sameTarget()
              ? _unattempted(ledger, movies.map((item) => item.id).toList())
              : const {},
        );
      }
      // Re-read the attempted item on the original instance. Preserve all
      // current fields rather than replaying the old entity after a lost ACK.
      try {
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryBlocked,
            originalIds: movies.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final current = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getMovie(failed!.id),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            current.id != failed.id ||
            current.tmdbId != failed.tmdbId) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryBlocked,
            originalIds: movies.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        if (current.monitored == monitored) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryAlreadyCompleted,
            originalIds: movies.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            verifiedIndex: movies.indexWhere((item) => item.id == failed!.id),
          );
        }
        targets = [current];
      } catch (_) {
        return _showRetryOutcome(
          context,
          navigator,
          ledger,
          monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
          l10n.operationRetryBlocked,
          originalIds: movies.map((item) => item.id).toList(),
          targetAvailable: () => sameTarget(),
          manualVerification: true,
        );
      }
    }
    return null;
  }

  // ---- Series equivalents ------------------------------------------------

  Future<BatchActionResult?> deleteSeriesList(
    BuildContext context,
    List<int> seriesIds, {
    required bool deleteFiles,
  }) async {
    final l10n = context.l10n;
    final initialRepository = _ref.read(seriesRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: l10n.seriesNoSonarrInstance);
    }
    final origin = _ref.read(currentSonarrInstanceProvider);
    bool sameTarget() =>
        (origin?.sameConfiguredTarget(
              _ref.read(currentSonarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(seriesRepositoryProvider) != null;
    SeriesRepository repository() {
      if (origin == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(seriesRepositoryProvider)!;
    }

    final navigator = Navigator.of(context);
    // Catalog identity from the original selection. No identity, no retry.
    final original = {
      if (origin != null && !deleteFiles)
        for (final item
            in _ref.read(seriesProvider).asData?.value ?? <Series>[])
          item.id: item.tvdbId,
    };
    final options = await _confirmDeletion(
      context,
      title: l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
      content: deleteFiles
          ? l10n.sharedBatchDeleteSeriesWithFiles
          : l10n.sharedBatchDeleteSeriesKeepFiles,
    );
    if (options == null || !context.mounted) return null;
    final ledger = OperationProgressLedger(_seriesLabels(seriesIds));
    var targets = List<int>.of(seriesIds);
    var count = 0;
    while (context.mounted) {
      final progress = OperationProgressDialog.show(
        navigator,
        title: l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
        ledger: ledger,
      );
      int? failed;
      Object? error;
      for (var i = 0; i < targets.length; i++) {
        final progressIndex = seriesIds.indexOf(targets[i]);
        progress.start(progressIndex);
        if (!context.mounted) {
          progress.close();
          return null;
        }
        try {
          if (origin != null && !sameTarget()) {
            throw StateError(l10n.operationTargetChanged);
          }
          await repository().deleteSeries(
            targets[i],
            deleteFiles: deleteFiles,
            addExclusion: options.addExclusion,
          );
          count++;
          progress.finish(progressIndex);
        } catch (e) {
          failed = targets[i];
          error = e;
          progress.finish(progressIndex, succeeded: false);
          break;
        }
      }
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(seriesProvider);
      final message = error == null
          ? deleteFiles
                ? l10n.sharedBatchDeletedSeriesAndFiles(count)
                : l10n.sharedBatchDeletedSeries(count)
          : l10n.sharedBatchDeleteSeriesPartial(
              count,
              seriesIds.length,
              describeError(error, l10n),
            );
      // Only the single catalog deletion (without media or exclusion side
      // effects) can be safely checked by reading the surviving catalog item.
      final eligible =
          failed != null &&
          origin != null &&
          original.containsKey(failed) &&
          !deleteFiles &&
          !options.addExclusion;
      final retry = await progress.showResult(
        message,
        retryFailed: eligible,
        manualVerification: failed != null && !eligible,
      );
      if (!retry || failed == null || !context.mounted) {
        return BatchActionResult(
          message: message,
          refreshCatalog: count > 0,
          unattemptedIds: context.mounted && sameTarget()
              ? _unattempted(ledger, seriesIds)
              : const {},
        );
      }
      try {
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
            l10n.operationRetryBlocked,
            originalIds: seriesIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final current = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getSeriesById(failed!),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            current.id != failed ||
            current.tvdbId != original[failed]) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
            l10n.operationRetryBlocked,
            originalIds: seriesIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final confirmed = await _confirm(
          context,
          title: l10n.sharedBatchDeleteSeriesTitle(1),
          content:
              '${l10n.sharedBatchDeleteSeriesKeepFiles}\n\n${ledger.labels[seriesIds.indexOf(failed)]}',
        );
        if (!context.mounted) return null;
        if (confirmed != true) {
          return BatchActionResult(
            message: message,
            refreshCatalog: count > 0,
            unattemptedIds: context.mounted && sameTarget()
                ? _unattempted(ledger, seriesIds)
                : const {},
          );
        }
        // Confirmations await user input: check target and item again.
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
            l10n.operationRetryBlocked,
            originalIds: seriesIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final rechecked = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getSeriesById(failed!),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            rechecked.id != failed ||
            rechecked.tvdbId != original[failed]) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
            l10n.operationRetryBlocked,
            originalIds: seriesIds,
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        targets = [failed];
      } on NotFoundError {
        // An item-endpoint 404 alone is not proof of removal (for example, a
        // proxy may return 404). Confirm against a fresh, successful catalog
        // read on the same target, also checking for re-added external IDs.
        if (!context.mounted) return null;
        return _confirmCatalogAbsence(
          context,
          navigator,
          l10n,
          ledger: ledger,
          title: l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
          verifiedIndex: seriesIds.indexOf(failed),
          originalIds: seriesIds,
          sameTarget: sameTarget,
          refresh: () => _ref.invalidate(seriesProvider),
          isAbsent: () async {
            final catalog = await repository().getSeries();
            return !catalog.any(
              (item) => item.id == failed || item.tvdbId == original[failed],
            );
          },
        );
      } catch (_) {
        return _showRetryOutcome(
          context,
          navigator,
          ledger,
          l10n.sharedBatchDeleteSeriesTitle(seriesIds.length),
          l10n.operationRetryBlocked,
          originalIds: seriesIds,
          targetAvailable: () => sameTarget(),
          manualVerification: true,
        );
      }
    }
    return null;
  }

  Future<BatchActionResult?> deleteSeriesFiles(
    BuildContext context,
    List<int> seriesIds,
  ) async {
    final initialRepository = _ref.read(seriesRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: context.l10n.seriesNoSonarrInstance);
    }
    final origin = _ref.read(currentSonarrInstanceProvider);
    bool sameTarget() =>
        (origin?.sameConfiguredTarget(
              _ref.read(currentSonarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(seriesRepositoryProvider) != null;
    SeriesRepository repository() {
      if (origin == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(seriesRepositoryProvider)!;
    }

    return _deleteFilesWithRetry(
      context,
      ids: seriesIds,
      requireTarget: origin != null,
      targetAvailable: () => sameTarget(),
      identity: (id) async => (await repository().getSeriesById(id)).tvdbId,
      readFiles: (id) => repository().getSeriesFiles(id),
      deleteAll: (id) => repository().deleteSeriesFiles(id),
      deleteOne: (id) => repository().deleteSeriesFile(id),
      labels: _seriesLabels,
      title: context.l10n.sharedBatchDeleteSeriesFilesTitle,
      content: context.l10n.sharedBatchDeleteSeriesFilesContent,
      invalidate: () => _ref.invalidate(seriesProvider),
    );
  }

  Future<BatchActionResult?> purgeSeriesList(
    BuildContext context,
    List<int> seriesIds,
  ) async {
    final l10n = context.l10n;
    final purgeService = _ref.read(purgeServiceProvider);
    final minimumSeedingDays = _ref.read(settingsProvider).minimumSeedingDays;
    final navigator = Navigator.of(context);

    final confirmed = await _confirm(
      context,
      title: l10n.sharedBatchPurgeSeriesTitle(seriesIds.length),
      content: l10n.sharedBatchPurgeSeriesContent,
    );
    if (confirmed != true) return null;

    if (!context.mounted) return null;
    SeedingAction? action;
    try {
      action = await resolveSeedingAction(
        context: context,
        minimumSeedingDays: minimumSeedingDays,
        preview: (seconds) async {
          final previews = await Future.wait(
            seriesIds.map(
              (id) => purgeService.previewSeries(
                id,
                minimumSeedingSeconds: seconds,
              ),
            ),
          );
          final all = <Torrent>[];
          final crossSeedCandidates = <Torrent>[];
          final below = <Torrent>[];
          for (final p in previews) {
            all.addAll(p.torrentsToDelete);
            crossSeedCandidates.addAll(p.crossSeedCandidates);
            below.addAll(p.belowThreshold);
          }
          return PurgePreview(
            torrentsToDelete: all,
            crossSeedCandidates: crossSeedCandidates,
            belowThreshold: below,
            qbittorrentSkipped: previews.any((p) => p.qbittorrentSkipped),
          );
        },
      );
    } catch (e) {
      return BatchActionResult(
        message: l10n.sharedBatchPreviewFailed(describeError(e, l10n)),
      );
    }

    if (action == null || action == SeedingAction.cancel) return null;
    if (!context.mounted) return null;
    final Set<String> approvedCrossSeedHashes;
    try {
      approvedCrossSeedHashes = await _resolveCrossSeedApprovals(
        context,
        () => Future.wait(
          seriesIds.map(
            (id) => purgeService.previewSeries(
              id,
              minimumSeedingSeconds: minimumSeedingDays * 86400,
            ),
          ),
        ),
        action: action,
        minimumSeedingSeconds: minimumSeedingDays * 86400,
      );
    } catch (e) {
      return BatchActionResult(
        message: l10n.sharedBatchPreviewCrossSeedsFailed(
          describeError(e, l10n),
        ),
      );
    }
    if (!context.mounted) return null;
    final progress = OperationProgressDialog.show(
      navigator,
      title: l10n.sharedBatchPurgeSeriesTitle(seriesIds.length),
      labels: _seriesLabels(seriesIds),
    );

    try {
      final result = await purgeService.purgeSeriesList(
        seriesIds,
        action: action,
        minimumSeedingSeconds: minimumSeedingDays * 86400,
        approvedCrossSeedHashes: approvedCrossSeedHashes,
        onProgress: (index, succeeded) {
          if (succeeded == null) {
            progress.start(index);
          } else {
            progress.finish(index, succeeded: succeeded);
          }
        },
      );
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(seriesProvider);
      _ref.read(notificationActionsProvider.notifier).refresh();
      return _showResult(
        progress,
        BatchActionResult(
          message: _purgeMessage(
            l10n,
            result,
            total: seriesIds.length,
            purgedLabel: l10n.sharedBatchPurgedSeries(seriesIds.length),
          ),
          refreshCatalog: true,
        ),
      );
    } catch (e) {
      // Catalog entries may be gone already, so the list must not keep them.
      _ref.invalidate(seriesProvider);
      if (!context.mounted) {
        progress.close();
        return null;
      }
      return _showResult(
        progress,
        BatchActionResult(
          message: l10n.sharedBatchPurgeFailed(describeError(e, l10n)),
          refreshCatalog: true,
        ),
      );
    }
  }

  /// Batch-sets the monitored flag of the selected series. Season flags are
  /// left as they are, mirroring the unit toggle. Non-destructive, so no
  /// confirmation dialog is shown.
  Future<BatchActionResult?> setSeriesMonitored(
    BuildContext context,
    List<Series> seriesList, {
    required bool monitored,
  }) async {
    final l10n = context.l10n;
    final initialRepository = _ref.read(seriesRepositoryProvider);
    if (initialRepository == null) {
      return BatchActionResult(message: l10n.seriesNoSonarrInstance);
    }
    final instance = _ref.read(currentSonarrInstanceProvider);
    bool sameTarget() =>
        (instance?.sameConfiguredTarget(
              _ref.read(currentSonarrInstanceProvider),
            ) ??
            false) &&
        _ref.read(seriesRepositoryProvider) != null;
    SeriesRepository repository() {
      if (instance == null) return initialRepository;
      if (!sameTarget()) throw StateError(context.l10n.operationTargetChanged);
      return _ref.read(seriesRepositoryProvider)!;
    }

    final navigator = Navigator.of(context);
    final ledger = OperationProgressLedger(
      seriesList.map((item) => item.title).toList(),
    );
    var targets = List<Series>.of(seriesList);
    var updated = 0;
    while (context.mounted) {
      final progress = OperationProgressDialog.show(
        navigator,
        title: monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
        ledger: ledger,
      );
      Series? failed;
      Object? error;
      for (var index = 0; index < targets.length; index++) {
        final item = targets[index];
        final progressIndex = seriesList.indexWhere(
          (original) => original.id == item.id,
        );
        progress.start(progressIndex);
        try {
          if (instance != null && !sameTarget()) {
            throw StateError(l10n.operationTargetChanged);
          }
          await repository().updateSeries(item.copyWith(monitored: monitored));
          updated++;
          progress.finish(progressIndex);
        } catch (e) {
          failed = item;
          error = e;
          progress.finish(progressIndex, succeeded: false);
          break;
        }
      }
      if (!context.mounted) {
        progress.close();
        return null;
      }
      _ref.invalidate(seriesProvider);
      final message = error == null
          ? monitored
                ? l10n.sharedBatchMonitoredSeries(updated)
                : l10n.sharedBatchUnmonitoredSeries(updated)
          : l10n.sharedBatchUpdateSeriesPartial(
              updated,
              seriesList.length,
              describeError(error, l10n),
            );
      final retry = await progress.showResult(
        message,
        retryFailed: failed != null && instance != null,
        manualVerification: failed != null && instance == null,
      );
      if (!retry || failed == null || !context.mounted) {
        return BatchActionResult(
          message: message,
          refreshCatalog: updated > 0,
          unattemptedIds: context.mounted && sameTarget()
              ? _unattempted(ledger, seriesList.map((item) => item.id).toList())
              : const {},
        );
      }
      // Re-read the attempted item on the original instance. Preserve all
      // current fields rather than replaying the old entity after a lost ACK.
      try {
        if (!sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryBlocked,
            originalIds: seriesList.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        final current = await _verifyTarget(
          navigator,
          l10n,
          () => repository().getSeriesById(failed!.id),
        );
        if (!context.mounted) return null;
        if (!sameTarget() ||
            current.id != failed.id ||
            current.tvdbId != failed.tvdbId) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryBlocked,
            originalIds: seriesList.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            manualVerification: true,
          );
        }
        if (current.monitored == monitored) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
            l10n.operationRetryAlreadyCompleted,
            originalIds: seriesList.map((item) => item.id).toList(),
            targetAvailable: () => sameTarget(),
            verifiedIndex: seriesList.indexWhere(
              (item) => item.id == failed!.id,
            ),
          );
        }
        targets = [current];
      } catch (_) {
        return _showRetryOutcome(
          context,
          navigator,
          ledger,
          monitored ? l10n.commonMonitor : l10n.commonUnmonitor,
          l10n.operationRetryBlocked,
          originalIds: seriesList.map((item) => item.id).toList(),
          targetAvailable: () => sameTarget(),
          manualVerification: true,
        );
      }
    }
    return null;
  }

  // ---- Torrents ----------------------------------------------------------

  /// Batch-deletes [torrents] from qBittorrent together with their files on
  /// disk.
  ///
  /// Applies the same seeding-time rule as the library purge: when any torrent
  /// seeded for less than the configured minimum, [showSeedingWarningDialog]
  /// lets the user cancel, keep those torrents seeding, or delete them all.
  ///
  /// Returns `null` when the user cancels or dismisses a dialog, so nothing
  /// was deleted.
  Future<BatchActionResult?> deleteTorrentsWithFiles(
    BuildContext context,
    List<Torrent> torrents,
  ) async {
    if (torrents.isEmpty) return null;
    final l10n = context.l10n;
    if (_ref.read(qbittorrentServiceProvider) == null) {
      return BatchActionResult(
        message: l10n.sharedTorrentsNoQbittorrent,
        keepSelection: true,
      );
    }

    final minimumSeedingDays = _ref.read(settingsProvider).minimumSeedingDays;
    final navigator = Navigator.of(context);

    final confirmed = await _confirm(
      context,
      title: l10n.sharedTorrentsDeleteTitle(torrents.length),
      content: l10n.sharedTorrentsDeleteContent,
    );
    if (confirmed != true) return null;
    if (!context.mounted) return null;

    final plan = planTorrentBulkDelete(
      torrents,
      minimumSeedingDays: minimumSeedingDays,
    );
    var action = SeedingAction.deleteAll;
    if (plan.requiresSeedingAction) {
      final chosen = await showSeedingWarningDialog(
        context: context,
        belowThreshold: plan.belowThreshold,
        minimumSeedingDays: minimumSeedingDays,
        footnote: plan.belowThreshold.length == torrents.length
            ? l10n.sharedTorrentsKeepSeedingAll
            : l10n.sharedTorrentsKeepSeedingSome,
      );
      if (chosen == null || chosen == SeedingAction.cancel) return null;
      action = chosen;
    }

    final toDelete = resolveTorrentBulkDeleteTargets(
      plan.torrents,
      belowThresholdHashes: plan.belowThresholdHashes,
      action: action,
    );

    final kept = torrents.length - toDelete.length;
    if (toDelete.isEmpty) {
      return BatchActionResult(
        message: kept > 0
            ? l10n.sharedTorrentsNoneDeletedKept(kept)
            : l10n.sharedTorrentsNoneDeleted,
      );
    }
    if (!context.mounted) return null;

    final progress = OperationProgressDialog.show(
      navigator,
      title: l10n.sharedTorrentsDeleteTitle(toDelete.length),
      labels: const [],
    );

    try {
      await _ref
          .read(qbittorrentTorrentsProvider.notifier)
          .deleteTorrents(
            toDelete.map((t) => t.hash).toList(),
            deleteFiles: true,
          );
      if (!context.mounted) {
        progress.close();
        return null;
      }
      return _showResult(
        progress,
        BatchActionResult(
          message: kept > 0
              ? l10n.sharedTorrentsDeletedKept(toDelete.length, kept)
              : l10n.sharedTorrentsDeleted(toDelete.length),
        ),
      );
    } catch (e) {
      if (!context.mounted) {
        progress.close();
        return null;
      }
      return _showResult(
        progress,
        BatchActionResult(
          message: l10n.sharedTorrentsDeleteFailed(describeError(e, l10n)),
          keepSelection: true,
        ),
      );
    }
  }

  Future<BatchActionResult> _showResult(
    OperationProgressDialog progress,
    BatchActionResult result,
  ) async {
    await progress.showResult(result.message, manualVerification: true);
    return result;
  }

  /// Retrying a deleted-files operation is allowed only when the exact
  /// original file identities were observed before the attempted write and a
  /// fresh server read confirms that remaining files are a subset of them.
  /// Never replay the broad delete-all endpoint: it could include new files.
  Future<BatchActionResult?> _deleteFilesWithRetry(
    BuildContext context, {
    required List<int> ids,
    required bool requireTarget,
    required bool Function() targetAvailable,
    required Future<int> Function(int) identity,
    required Future<List<MediaFile>> Function(int) readFiles,
    required Future<int> Function(int) deleteAll,
    required Future<void> Function(int) deleteOne,
    required List<String> Function(List<int>) labels,
    required String Function(int) title,
    required String content,
    required VoidCallback invalidate,
  }) async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    if (await _confirm(context, title: title(ids.length), content: content) !=
            true ||
        !context.mounted) {
      return null;
    }
    final originals = <int, (int, List<MediaFile>)>{};
    final acknowledged = <int, Set<int>>{};
    final ledger = OperationProgressLedger(labels(ids));
    var targets = List<int>.of(ids);
    var retrying = false;
    var incompleteAttempt = false;
    var deleted = 0;
    Future<List<MediaFile>> pending(int id) async {
      final original = originals[id];
      if (original == null || !targetAvailable()) {
        throw StateError('Unverified target');
      }
      final currentIdentity = await identity(id);
      final current = await readFiles(id);
      if (!targetAvailable() ||
          currentIdentity != original.$1 ||
          current.any((file) => !original.$2.contains(file)) ||
          current.map((file) => file.id).toSet().length != current.length ||
          original.$2.map((file) => file.id).toSet().length !=
              original.$2.length) {
        throw StateError('Unverified target');
      }
      return current
          .where((file) => !(acknowledged[id]?.contains(file.id) ?? false))
          .toList();
    }

    while (context.mounted) {
      final progress = OperationProgressDialog.show(
        navigator,
        title: title(ids.length),
        ledger: ledger,
      );
      int? failed;
      Object? error;
      for (var i = 0; i < targets.length; i++) {
        final id = targets[i];
        final progressIndex = ids.indexOf(id);
        progress.start(progressIndex);
        try {
          if (!retrying) {
            if (requireTarget && !targetAvailable()) {
              throw StateError(l10n.operationTargetChanged);
            }
            // A failed optional snapshot does not change the original action;
            // it only makes this item ineligible for retry.
            if (targetAvailable()) {
              progress.verify(progressIndex);
              try {
                final mediaIdentity = await identity(id);
                final files = await readFiles(id);
                if (targetAvailable()) {
                  originals[id] = (mediaIdentity, List.of(files));
                }
              } catch (_) {}
            }
            if (!context.mounted) {
              progress.close();
              return null;
            }
            if (requireTarget && !targetAvailable()) {
              throw StateError(l10n.operationTargetChanged);
            }
            progress.start(progressIndex);
            try {
              deleted += await deleteAll(id);
            } catch (_) {
              incompleteAttempt = true;
              rethrow;
            }
          } else {
            progress.verify(progressIndex);
            final remaining = await pending(id);
            if (!context.mounted) {
              progress.close();
              return null;
            }
            for (final file in remaining) {
              progress.verify(progressIndex);
              final checked = await pending(id);
              if (!context.mounted) {
                progress.close();
                return null;
              }
              // A vanished file must not be resent; a new or changed identity
              // causes pending() to abort before any further write.
              if (!checked.contains(file)) continue;
              progress.start(progressIndex);
              try {
                await deleteOne(file.id);
              } catch (_) {
                incompleteAttempt = true;
                rethrow;
              }
              acknowledged.putIfAbsent(id, () => <int>{}).add(file.id);
              deleted++;
            }
          }
          progress.finish(progressIndex);
        } catch (e) {
          failed = id;
          error = e;
          progress.finish(progressIndex, succeeded: false);
          break;
        }
      }
      if (!context.mounted) {
        progress.close();
        return null;
      }
      invalidate();
      final message = error == null
          ? incompleteAttempt
                ? l10n.operationConfirmedFileDeletes(deleted)
                : l10n.sharedBatchDeletedFiles(deleted)
          : l10n.sharedBatchDeleteFilesFailed(describeError(error, l10n));
      final eligible =
          failed != null && originals.containsKey(failed) && targetAvailable();
      final retry = await progress.showResult(
        message,
        retryFailed: eligible,
        manualVerification: failed != null && !eligible,
      );
      if (!retry || failed == null || !context.mounted) {
        return BatchActionResult(
          message: message,
          refreshCatalog: true,
          unattemptedIds: context.mounted && targetAvailable()
              ? _unattempted(ledger, ids)
              : const {},
        );
      }
      try {
        final remaining = await _verifyTarget(
          navigator,
          l10n,
          () => pending(failed!),
        );
        if (!context.mounted) return null;
        if (remaining.isEmpty) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            title(ids.length),
            l10n.operationRetryAlreadyCompleted,
            originalIds: ids,
            targetAvailable: () => targetAvailable(),
            verifiedIndex: ids.indexOf(failed),
          );
        }
        if (await _confirm(
                  context,
                  title: title(1),
                  content: '$content\n\n${ledger.labels[ids.indexOf(failed)]}',
                ) !=
                true ||
            !context.mounted) {
          return BatchActionResult(
            message: message,
            refreshCatalog: true,
            unattemptedIds: context.mounted && targetAvailable()
                ? _unattempted(ledger, ids)
                : const {},
          );
        }
        // Revalidation immediately before the writes happens inside pending().
        targets = [failed];
        retrying = true;
      } catch (_) {
        return _showRetryOutcome(
          context,
          navigator,
          ledger,
          title(ids.length),
          l10n.operationRetryBlocked,
          originalIds: ids,
          targetAvailable: () => targetAvailable(),
          manualVerification: true,
        );
      }
    }
    return null;
  }

  Future<BatchActionResult?> _confirmCatalogAbsence(
    BuildContext context,
    NavigatorState navigator,
    AppLocalizations l10n, {
    required OperationProgressLedger ledger,
    required String title,
    required int verifiedIndex,
    required List<int> originalIds,
    required bool Function() sameTarget,
    required VoidCallback refresh,
    required Future<bool> Function() isAbsent,
  }) async {
    if (!context.mounted) return null;
    try {
      if (sameTarget()) {
        final absent = await _verifyTarget(navigator, l10n, isAbsent);
        if (!context.mounted) return null;
        if (sameTarget()) {
          // The initial action invalidated the list before the readback; its
          // cached item may still be visible. Refresh from the verified target.
          refresh();
        }
        if (absent && sameTarget()) {
          return _showRetryOutcome(
            context,
            navigator,
            ledger,
            title,
            l10n.operationRetryCatalogAbsent,
            originalIds: originalIds,
            targetAvailable: sameTarget,
            verifiedIndex: verifiedIndex,
          );
        }
      }
    } catch (_) {
      // A failed catalog read is not evidence that the item disappeared.
    }
    return _showRetryOutcome(
      context,
      navigator,
      ledger,
      title,
      l10n.operationRetryBlocked,
      originalIds: originalIds,
      targetAvailable: sameTarget,
      manualVerification: true,
    );
  }

  Future<BatchActionResult?> _showRetryOutcome(
    BuildContext context,
    NavigatorState navigator,
    OperationProgressLedger ledger,
    String title,
    String message, {
    required List<int> originalIds,
    required bool Function() targetAvailable,
    int? verifiedIndex,
    bool manualVerification = false,
  }) async {
    if (!context.mounted) return null;
    final progress = OperationProgressDialog.show(
      navigator,
      title: title,
      ledger: ledger,
    );
    if (verifiedIndex != null) progress.finish(verifiedIndex);
    await progress.showResult(message, manualVerification: manualVerification);
    if (!context.mounted) return null;
    return BatchActionResult(
      message: message,
      refreshCatalog: true,
      unattemptedIds: targetAvailable()
          ? _unattempted(ledger, originalIds)
          : const {},
    );
  }

  Future<T> _verifyTarget<T>(
    NavigatorState navigator,
    AppLocalizations l10n,
    Future<T> Function() read,
  ) async {
    final verification = OperationProgressDialog.show(
      navigator,
      title: l10n.operationVerifying,
    );
    try {
      return await read();
    } finally {
      verification.close();
    }
  }

  // ---- helpers -----------------------------------------------------------

  Future<Set<String>> _resolveCrossSeedApprovals(
    BuildContext context,
    Future<List<PurgePreview>> Function() previews, {
    required SeedingAction action,
    required int minimumSeedingSeconds,
  }) async {
    final candidates = <Torrent>[];
    for (final preview in await previews()) {
      candidates.addAll(preview.crossSeedCandidates);
    }
    if (!context.mounted) return const {};
    return resolveCrossSeedApprovals(
      context: context,
      crossSeedCandidates: candidates,
      action: action,
      minimumSeedingSeconds: minimumSeedingSeconds,
    );
  }

  Future<bool?> _confirm(
    BuildContext context, {
    required String title,
    required String content,
  }) {
    final theme = Theme.of(context);
    return showDialog<bool>(
      context: context,
      builder: (context) => Semantics(
        identifier: SemanticsIdentifiers.batchConfirmDialog,
        container: true,
        child: AppAlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
              ),
              child: Text(context.l10n.commonConfirm),
            ),
          ],
        ),
      ),
    );
  }

  Future<_BatchDeleteOptions?> _confirmDeletion(
    BuildContext context, {
    required String title,
    required String content,
  }) {
    final theme = Theme.of(context);
    var addExclusion = false;
    return showDialog<_BatchDeleteOptions>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Semantics(
          identifier: SemanticsIdentifiers.batchDeleteDialog,
          container: true,
          child: AppAlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(content),
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: addExclusion,
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.sharedAddImportExclusion),
                  subtitle: Text(context.l10n.sharedAddImportExclusionSubtitle),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (value) {
                    setState(() => addExclusion = value ?? false);
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.l10n.commonCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  _BatchDeleteOptions(addExclusion: addExclusion),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                ),
                child: Text(context.l10n.commonConfirm),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<String> _movieLabels(List<int> ids) => [
    for (final id in ids) itemTitles[id] ?? '#$id',
  ];

  List<String> _seriesLabels(List<int> ids) => [
    for (final id in ids) itemTitles[id] ?? '#$id',
  ];
}

class _BatchDeleteOptions {
  final bool addExclusion;

  const _BatchDeleteOptions({required this.addExclusion});
}
