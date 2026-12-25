import '../../domain/models/models.dart';

/// Pace of the reads that wait for qBittorrent to report a pause or resume.
///
/// qBittorrent accepts a pause or resume at once but only reports the new
/// state on its next refresh (1.5s by default).
const Duration torrentPauseSettleInterval = Duration(seconds: 1);

/// How many reads a pause or resume may take before giving up.
const int torrentPauseSettleAttempts = 5;

/// Outcome of waiting for qBittorrent to report a pause or resume state.
class TorrentPauseSettleResult {
  /// Whether every requested hash reached [paused] (or disappeared) within the
  /// configured number of attempts.
  final bool settled;

  /// Number of list reads performed while waiting.
  final int attempts;

  /// Hashes that still had not reached [paused] on the final read.
  final List<String> unsettledHashes;

  /// Latest torrent list read during settling.
  final List<Torrent> torrents;

  const TorrentPauseSettleResult({
    required this.settled,
    required this.attempts,
    required this.unsettledHashes,
    required this.torrents,
  });
}

/// Polls [fetchTorrents] up to [maxAttempts] times (waiting [interval] between
/// attempts) until every hash in [hashes] satisfies [torrentPauseSettled].
///
/// Uses [torrentPauseSettleAttempts] (5) and [torrentPauseSettleInterval] (1s)
/// by default so the agent and the UI share the same settling constants.
Future<TorrentPauseSettleResult> waitForTorrentPauseSettle({
  required Iterable<String> hashes,
  required bool paused,
  required Future<List<Torrent>> Function() fetchTorrents,
  Future<void> Function(Duration duration) delay = Future<void>.delayed,
  int maxAttempts = torrentPauseSettleAttempts,
  Duration interval = torrentPauseSettleInterval,
}) async {
  final targetHashes = hashes.toList(growable: false);
  if (targetHashes.isEmpty || maxAttempts <= 0) {
    return const TorrentPauseSettleResult(
      settled: true,
      attempts: 0,
      unsettledHashes: [],
      torrents: [],
    );
  }

  var latestTorrents = const <Torrent>[];
  var unsettled = targetHashes;
  for (var attempt = 1; attempt <= maxAttempts; attempt++) {
    latestTorrents = await fetchTorrents();
    unsettled = [
      for (final hash in targetHashes)
        if (!torrentPauseSettled(latestTorrents, hash, paused: paused)) hash,
    ];
    if (unsettled.isEmpty) {
      return TorrentPauseSettleResult(
        settled: true,
        attempts: attempt,
        unsettledHashes: const [],
        torrents: latestTorrents,
      );
    }
    if (attempt < maxAttempts) {
      await delay(interval);
    }
  }

  return TorrentPauseSettleResult(
    settled: false,
    attempts: maxAttempts,
    unsettledHashes: List<String>.unmodifiable(unsettled),
    torrents: latestTorrents,
  );
}

/// Whether [torrents] no longer has to be read again for the torrent [hash]
/// to show the [paused] state: it reports that state, or it is gone.
bool torrentPauseSettled(
  Iterable<Torrent> torrents,
  String hash, {
  required bool paused,
}) {
  final normalizedHash = hash.toLowerCase();
  final reported = torrents
      .where((torrent) => torrent.hash.toLowerCase() == normalizedHash)
      .firstOrNull;
  return reported == null || reported.status.isPaused == paused;
}
