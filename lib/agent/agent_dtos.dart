import '../domain/models/models.dart';
import '../presentation/screens/activity/providers/watching_provider.dart';
import '../presentation/screens/calendar/providers/calendar_provider.dart';
import '../presentation/widgets/instance_load_failure_banner.dart';
import 'agent_redaction.dart';

/// Strict allowlist DTO mappers for the agent API.
///
/// Secrets (`apiKey`, `headers`, passwords, `userSession`, `ownedApiKey`,
/// `ownedApiKeyDevice`), URL userinfo, and `magnetUri` are never included.
class AgentDtos {
  AgentDtos._();

  /// Safe representation of an [Instance].
  static Map<String, dynamic> instance(Instance item) {
    return {
      'id': item.id,
      'type': item.type.name,
      'label': item.label,
      'name': item.name,
      'version': item.version,
      'mode': item.mode.name,
      'url': redactUrlUserInfo(item.url),
      'hasAlternativeUrl': item.alternativeUrl?.trim().isNotEmpty ?? false,
      'credentialsUnreadable': item.credentialsUnreadable,
      'hasApiKey': item.apiKey.isNotEmpty,
      'hasSession': item.userSession != null,
      'tagCount': item.tags.length,
    };
  }

  /// Safe representation of a Radarr [Movie].
  static Map<String, dynamic> movie(Movie item) {
    return {
      'id': item.guid,
      'instanceId': item.instanceId,
      'tmdbId': item.tmdbId,
      'imdbId': item.imdbId,
      'title': item.title,
      'sortTitle': item.sortTitle,
      'year': item.year,
      'runtime': item.runtime,
      'status': item.status.name,
      'monitored': item.monitored,
      'isAvailable': item.isAvailable,
      'hasFile': item.hasFile ?? false,
      'sizeOnDisk': item.sizeOnDisk ?? 0,
      'qualityProfileId': item.qualityProfileId,
      'tags': List<int>.from(item.tags),
    };
  }

  /// Safe representation of a Sonarr [Series].
  static Map<String, dynamic> series(Series item) {
    return {
      'id': item.guid,
      'instanceId': item.instanceId,
      'tvdbId': item.tvdbId,
      'imdbId': item.imdbId,
      'tmdbId': item.tmdbId,
      'title': item.title,
      'sortTitle': item.sortTitle,
      'year': item.year,
      'status': item.status.name,
      'seriesType': item.seriesType.name,
      'monitored': item.monitored,
      'ended': item.ended,
      'seasonCount': item.seasonCount,
      'episodeCount': item.episodeCount,
      'episodeFileCount': item.episodeFileCount,
      'percentOfEpisodes': item.percentOfEpisodes,
      'tags': List<int>.from(item.tags),
    };
  }

  /// Safe representation of a [CalendarEvent].
  static Map<String, dynamic> calendarEvent(CalendarEvent item) {
    return {
      'instanceId': item.instanceId,
      'instanceType': item.instanceType?.name,
      'type': item.type.name,
      'releaseDate': item.releaseDate.toUtc().toIso8601String(),
      'calendarDay': item.calendarDay.toIso8601String().split('T').first,
      'title': item.title,
      'subtitle': item.subtitle,
      'isMovie': item.isMovie,
      'isEpisode': item.isEpisode,
      'isMonitored': item.isMonitored,
      'isPremiere': item.isPremiere,
      'isSpecial': item.isSpecial,
      'movieId': item.movie?.guid,
      'seriesId': item.series?.guid,
      'episodeId': item.episode?.id,
      'seasonNumber': item.episode?.seasonNumber,
      'episodeNumber': item.episode?.episodeNumber,
    };
  }

  /// Safe representation of a [QueueItem].
  static Map<String, dynamic> queueItem(QueueItem item) {
    return {
      'id': item.id,
      'instanceId': item.instanceId,
      'instanceType': item.instanceType?.name,
      'title': item.title,
      'displayTitle': item.displayTitle,
      'status': item.status.name,
      'trackedDownloadStatus': item.trackedDownloadStatus,
      'trackedDownloadState': item.trackedDownloadState,
      'protocol': item.protocol,
      'downloadClient': item.downloadClient,
      'downloadId': item.downloadId,
      'size': item.size,
      'sizeleft': item.sizeleft,
      'progressPercent': item.progressPercent,
      'estimatedCompletionTime': item.estimatedCompletionTime
          ?.toUtc()
          .toIso8601String(),
      'hasWarning': item.hasWarning,
      'hasError': item.hasError,
      'needsManualImport': item.needsManualImport,
      'movieId': item.movieId ?? item.movie?.guid,
      'seriesId': item.seriesId ?? item.series?.guid,
      'episodeId': item.episodeId ?? item.episode?.id,
      'seasonNumber': item.seasonNumber ?? item.episode?.seasonNumber,
      'errorMessage': item.errorMessage == null
          ? null
          : redactErrorMessage(item.errorMessage!),
    };
  }

  /// Safe representation of a [WatchingFeed].
  static Map<String, dynamic> watchingFeed(WatchingFeed feed) {
    return {
      'continueWatching': feed.continueWatching.map(watchingItem).toList(),
      'nextUp': feed.nextUp.map(watchingItem).toList(),
    };
  }

  /// Safe representation of a [WatchingItem].
  static Map<String, dynamic> watchingItem(WatchingItem item) {
    return {
      'jellyfinItemId': item.jellyfinItem.id,
      'type': item.isMovie ? 'movie' : 'episode',
      'displayTitle': item.displayTitle,
      'subtitle': item.subtitle,
      'mediaInstanceId': item.mediaInstance.id,
      'mediaInstanceType': item.mediaInstance.type.name,
      'movieId': item.movie?.guid,
      'seriesId': item.series?.guid,
      'hasResumePosition': item.hasResumePosition,
      'progress': item.progress,
      'positionSeconds': item.positionDuration.inSeconds,
      'totalSeconds': item.totalDuration?.inSeconds,
    };
  }

  /// Safe representation of a qBittorrent [Torrent].
  ///
  /// Explicitly omits `magnetUri`.
  static Map<String, dynamic> torrent(Torrent item) {
    return {
      'hash': item.hash,
      'name': item.name,
      'size': item.size,
      'progress': item.progress,
      'dlspeed': item.dlspeed,
      'upspeed': item.upspeed,
      'eta': item.eta,
      'ratio': item.ratio,
      'status': item.status.name,
      'state': item.state,
      'category': item.category,
      'tags': List<String>.from(item.tags),
      'savePath': item.savePath,
      'numSeeds': item.numSeeds,
      'numLeechs': item.numLeechs,
      'downloaded': item.downloaded,
      'uploaded': item.uploaded,
      'amountLeft': item.amountLeft,
      'addedOn': item.addedOn,
      'priority': item.priority,
      'seedingTime': item.seedingTime,
      'completionOn': item.completionOn,
      'hasMetadata': item.hasMetadata,
      'isComplete': item.isComplete,
      'isPaused': item.status.isPaused,
      'isSeeding': item.status.isSeeding,
    };
  }

  /// Safe representation of a [HistoryEvent].
  static Map<String, dynamic> historyEvent(HistoryEvent item) {
    return {
      'id': item.id,
      'instanceId': item.instanceId,
      'eventType': item.eventType.name,
      'date': item.date.toUtc().toIso8601String(),
      'sourceTitle': item.sourceTitle == null
          ? null
          : sanitizeAgentText(item.sourceTitle!),
      'movieId': item.movieId,
      'seriesId': item.seriesId,
      'episodeId': item.episodeId,
      'quality': item.quality.quality.name,
      'downloadId': item.downloadId,
      'indexer': item.indexer,
      'downloadClient': item.downloadClient,
      'description': sanitizeAgentText(item.description),
    };
  }

  /// Safe representation of an [InstanceLoadFailure].
  static Map<String, dynamic> instanceLoadFailure(InstanceLoadFailure failure) {
    return {
      'instanceId': failure.instanceId,
      'instanceType': failure.instanceType.name,
      'instanceLabel': failure.instanceLabel,
      'message': redactErrorMessage(failure.message),
    };
  }

  /// Safe representation of a [CalendarInstanceFailure].
  static Map<String, dynamic> calendarFailure(CalendarInstanceFailure failure) {
    return {
      'instanceId': failure.instanceId,
      'instanceType': failure.instanceType.name,
      'instanceLabel': failure.instanceLabel,
      'message': redactErrorMessage(failure.message),
    };
  }
}
