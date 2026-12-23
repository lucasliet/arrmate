import '../../domain/models/models.dart';

/// Extra files that belong to the episode file identified by [episodeFileId].
///
/// Sonarr returns every extra file of a series from one endpoint. The episode
/// details sheet must only show extras of the displayed episode, so items
/// whose [SeriesExtraFile.episodeFileId] does not match are dropped. A missing
/// or non-positive [episodeFileId] means the episode has no file, and the
/// result is empty.
List<SeriesExtraFile> seriesExtraFilesForEpisode(
  Iterable<SeriesExtraFile> extraFiles,
  int? episodeFileId,
) {
  if (episodeFileId == null || episodeFileId <= 0) {
    return const [];
  }
  return extraFiles
      .where((file) => file.episodeFileId == episodeFileId)
      .toList();
}

/// Episode file id used to match extras, or `null` when the episode has none.
///
/// Prefers [Episode.episodeFileId] and falls back to the embedded
/// [Episode.episodeFile] id when the episode payload omitted the former.
int? episodeFileIdForExtras(Episode episode) {
  final fileId = episode.episodeFileId ?? episode.episodeFile?.id;
  if (fileId == null || fileId <= 0) {
    return null;
  }
  return fileId;
}
