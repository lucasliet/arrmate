import 'package:flutter/foundation.dart';

import '../../../../domain/models/models.dart';

/// How sending one item ended.
class JellyfinImportResult {
  /// Outcome of an item sent without errors, or `null` when it failed.
  final JellyfinImportOutcome? outcome;

  /// Error of a failed item, translated by the UI.
  final Object? error;

  /// Creates the result of an item that did not fail.
  const JellyfinImportResult.success(JellyfinImportOutcome this.outcome)
    : error = null;

  /// Creates the result of an item that failed with [error].
  const JellyfinImportResult.failure(Object this.error) : outcome = null;

  /// Whether the item failed.
  bool get hasFailed => outcome == null;
}

/// An import under way or finished.
@immutable
class JellyfinImportRun {
  /// Jellyfin instance the items were read from.
  final Instance source;

  /// Radarr or Sonarr instance the items are sent to, also by every retry.
  final Instance target;

  /// Options chosen when the import started, also used by every retry.
  final JellyfinImportOptions options;

  /// Items of the import, in the order they are sent.
  final List<JellyfinImportCandidate> items;

  /// Results so far, by candidate id.
  final Map<String, JellyfinImportResult> results;

  /// Whether items are still being sent.
  final bool isRunning;

  /// Creates a run.
  const JellyfinImportRun({
    required this.source,
    required this.target,
    required this.options,
    required this.items,
    this.results = const {},
    this.isRunning = true,
  });

  /// Items that failed.
  List<JellyfinImportCandidate> get failedItems =>
      items.where((item) => results[item.id]?.hasFailed ?? false).toList();

  /// Number of items added to the catalog.
  int get addedCount => _count(JellyfinImportOutcome.added);

  /// Number of existing titles successfully repaired.
  int get repairedCount => _count(JellyfinImportOutcome.repaired);

  /// Number of items the catalog turned out to have already.
  int get existingCount => _count(JellyfinImportOutcome.alreadyInCatalog);

  int _count(JellyfinImportOutcome outcome) =>
      results.values.where((result) => result.outcome == outcome).length;

  /// Returns a copy with [result] recorded for the item with [id].
  JellyfinImportRun withResult(String id, JellyfinImportResult result) =>
      _copyWith(results: {...results, id: result});

  /// Returns a running copy without the results of the failed items.
  JellyfinImportRun retrying() => _copyWith(
    results: {
      for (final entry in results.entries)
        if (!entry.value.hasFailed) entry.key: entry.value,
    },
    isRunning: true,
  );

  /// Returns a copy that is no longer running.
  JellyfinImportRun finished() => _copyWith(isRunning: false);

  JellyfinImportRun _copyWith({
    Map<String, JellyfinImportResult>? results,
    bool? isRunning,
  }) {
    return JellyfinImportRun(
      source: source,
      target: target,
      options: options,
      items: items,
      results: results ?? this.results,
      isRunning: isRunning ?? this.isRunning,
    );
  }
}

/// State of the import of one [JellyfinImportType].
@immutable
class JellyfinImportState {
  /// Whether the Jellyfin library is being read.
  final bool isScanning;

  /// Number of library items read so far.
  final int scannedCount;

  /// Number of items in the library, `0` until the first page arrives.
  final int totalCount;

  /// Error that interrupted the reading, translated by the UI.
  final Object? scanError;

  /// Items that can be imported, in the Jellyfin order.
  final List<JellyfinImportCandidate> candidates;

  /// Items left out, with the reason.
  final List<JellyfinExcludedItem> excluded;

  /// Number of items the catalog already has.
  final int existingCount;

  /// Ids of the candidates chosen by the user.
  final Set<String> selectedIds;

  /// The import under way or finished, or `null` while choosing items.
  final JellyfinImportRun? run;

  /// Creates a state.
  const JellyfinImportState({
    this.isScanning = false,
    this.scannedCount = 0,
    this.totalCount = 0,
    this.scanError,
    this.candidates = const [],
    this.excluded = const [],
    this.existingCount = 0,
    this.selectedIds = const {},
    this.run,
  });

  /// Whether the whole library was read.
  bool get isScanComplete => !isScanning && scanError == null;

  /// Whether every candidate is selected.
  bool get isAllSelected =>
      candidates.isNotEmpty && selectedIds.length == candidates.length;

  /// Returns a copy with the given fields replaced.
  ///
  /// [scanError] and [run] are nullable, so they take a function that returns
  /// the new value.
  JellyfinImportState copyWith({
    bool? isScanning,
    int? scannedCount,
    int? totalCount,
    Object? Function()? scanError,
    List<JellyfinImportCandidate>? candidates,
    List<JellyfinExcludedItem>? excluded,
    int? existingCount,
    Set<String>? selectedIds,
    JellyfinImportRun? Function()? run,
  }) {
    return JellyfinImportState(
      isScanning: isScanning ?? this.isScanning,
      scannedCount: scannedCount ?? this.scannedCount,
      totalCount: totalCount ?? this.totalCount,
      scanError: scanError == null ? this.scanError : scanError(),
      candidates: candidates ?? this.candidates,
      excluded: excluded ?? this.excluded,
      existingCount: existingCount ?? this.existingCount,
      selectedIds: selectedIds ?? this.selectedIds,
      run: run == null ? this.run : run(),
    );
  }
}
