import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api/jellyfin_service.dart';
import '../../domain/models/models.dart';
import '../../presentation/l10n/error_messages.dart';
import '../../presentation/providers/instances_provider.dart';
import '../../presentation/providers/jellyfin_session_state_provider.dart';
import '../../presentation/screens/movies/providers/movie_metadata_provider.dart';
import '../../presentation/screens/player/playback_request.dart';
import '../../presentation/screens/series/providers/episode_providers.dart';
import '../../presentation/screens/series/providers/series_provider.dart';
import '../constants/app_constants.dart';
import '../extensions/context_extensions.dart';
import '../l10n/app_locale.dart';
import '../network/api_error.dart';
import '../utils/formatters.dart';
import '../utils/sensitive_data_redactor.dart';
import 'jellyfin_playback_reporter.dart';
import 'logger_service.dart';

/// Provider for the [PlaybackLaunchService].
final playbackLaunchServiceProvider = Provider<PlaybackLaunchService>(
  (ref) => PlaybackLaunchService(),
);

/// Outcome of a playback launch attempt.
sealed class PlaybackLaunchResult {
  const PlaybackLaunchResult();
}

/// The media was resolved and handed to the in-app player.
class PlaybackLaunched extends PlaybackLaunchResult {
  /// The request that was pushed to the player route.
  final PlaybackRequest request;

  /// Completes when the player route is popped, or `null` when the caller
  /// cannot observe it.
  final Future<void>? closed;

  /// Creates a successful launch result.
  const PlaybackLaunched(this.request, {this.closed});
}

/// Jellyfin has no playable item for the requested file, even after a
/// library scan.
class PlaybackTargetNotFound extends PlaybackLaunchResult {
  /// Creates a not-found result.
  const PlaybackTargetNotFound();
}

/// Playback could not be started (authentication, network, session error).
class PlaybackLaunchFailure extends PlaybackLaunchResult {
  /// Human readable description of what went wrong.
  final String message;

  /// Creates a failure result.
  const PlaybackLaunchFailure(this.message);
}

/// The user dismissed the status dialog, cancelling the launch.
class PlaybackLaunchCancelled extends PlaybackLaunchResult {
  /// Creates a cancelled result.
  const PlaybackLaunchCancelled();
}

// Track the exact dialog route so completing a request never pops an
// unrelated screen or another dialog. Dismissal prevents later navigation;
// a remote request already in flight may still finish.
class _PlaybackPreparation {
  final ValueNotifier<String> status;
  final NavigatorState navigator;
  late final DialogRoute<void> route;
  bool _closed = false;

  _PlaybackPreparation(BuildContext context)
    : status = ValueNotifier(context.l10n.playbackAuthenticating),
      navigator = Navigator.of(context, rootNavigator: true) {
    final l10n = context.l10n;
    route = DialogRoute<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.playbackPreparing),
        content: ValueListenableBuilder<String>(
          valueListenable: status,
          builder: (context, message, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(message),
              const SizedBox(height: paddingMd),
              const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.commonCancel),
          ),
        ],
      ),
    );
    unawaited(navigator.push(route).then((_) => _closed = true));
  }

  bool get dismissed => _closed || !route.isActive || !route.isCurrent;

  void update(String message) {
    if (!dismissed) status.value = message;
  }

  bool _finished = false;

  void finish() {
    if (_finished) return;
    _finished = true;
    if (navigator.mounted && route.isActive) {
      navigator.removeRoute(route);
    }
    // Dispose only after the transition has removed dialog listeners.
    unawaited(route.completed.then((_) => status.dispose()));
  }
}

/// Resolves a Radarr/Sonarr media file against the configured Jellyfin
/// server and hands the resulting stream to the in-app player.
///
/// The launch runs behind a dismissible status dialog: resolving a freshly
/// imported file may trigger a library scan and poll the catalog for a few
/// seconds. Dismissing the dialog cancels the launch (navigation is
/// skipped), although an in-flight server request cannot be aborted.
class PlaybackLaunchService {
  static const _logPrefix = 'PlaybackLaunchService';

  final JellyfinService Function(Instance instance) _jellyfinServiceFactory;

  /// Cached clients keyed by instance id (see [serviceFor]).
  final Map<String, JellyfinService> _servicesByInstanceId = {};

  /// Creates the service.
  ///
  /// [jellyfinServiceFactory] is an injection point for tests; production
  /// builds real [JellyfinService] clients from the resolved instance.
  PlaybackLaunchService({
    JellyfinService Function(Instance instance)? jellyfinServiceFactory,
  }) : _jellyfinServiceFactory = jellyfinServiceFactory ?? JellyfinService.new;

  /// Returns the [JellyfinService] for [instance], creating it through the
  /// injectable factory on first use (or when [instance] changes) and reusing
  /// it afterwards.
  ///
  /// Jellyfin invalidates the previous token of the same DeviceId on every
  /// authentication, so a fresh client per play would kill the playback
  /// session started from another screen. One cached client per instance
  /// keeps the resolver, the session builder and the reporter on the same
  /// authenticated session, while invalidating the cache if the instance
  /// configuration is edited.
  JellyfinService serviceFor(Instance instance) {
    final cached = _servicesByInstanceId[instance.id];
    if (cached != null && cached.instance == instance) {
      return cached;
    }
    final created = _jellyfinServiceFactory(instance);
    _servicesByInstanceId[instance.id] = created;
    return created;
  }

  /// Resolves the playable file of [movie] and starts playback.
  ///
  /// The file path comes from [movieFilesProvider]; the movie's own
  /// `movieFile` is used as a fallback when the metadata listing carries no
  /// path.
  Future<void> playMovie(
    BuildContext context,
    WidgetRef ref, {
    required Movie movie,
  }) async {
    if (!_ensureJellyfinConfigured(context, ref)) return;

    List<MediaFile> files;
    try {
      files = await ref.read(movieFilesProvider(movie.id).future);
    } catch (error, stackTrace) {
      logger.error(
        '[$_logPrefix] Failed to load files for movie "${movie.title}"',
        error,
        stackTrace,
      );
      if (context.mounted) {
        context.showErrorSnackBar(context.l10n.playbackLoadMovieFileFailed);
      }
      return;
    }

    final filePath = files
        .map((file) => file.path)
        .firstWhere(
          (path) => path != null && path.trim().isNotEmpty,
          orElse: () => movie.movieFile?.path,
        )
        ?.trim();
    if (filePath == null || filePath.isEmpty) {
      logger.warning(
        '[$_logPrefix] Movie "${movie.title}" has no file path to play',
      );
      if (context.mounted) {
        context.showErrorSnackBar(context.l10n.playbackNoMovieFile);
      }
      return;
    }

    if (!context.mounted) return;
    await playFile(
      context,
      ref,
      filePath: filePath,
      title: movie.title,
      productionYear: movie.year,
      tmdbId: movie.tmdbId,
      imdbId: movie.imdbId,
      isEpisode: false,
    );
  }

  /// Resolves the playable file of [episode] and starts playback.
  ///
  /// Sonarr episode listings are fetched without `includeEpisodeFile` /
  /// `includeSeries`, so the embedded [Episode.episodeFile] and
  /// [Episode.series] are usually null in production. When absent, the file
  /// is resolved through [episodeFileProvider] and the series through
  /// [seriesDetailsProvider] — the same sources the episode details UI uses.
  ///
  /// Episode provider ids (`tvdbId`, season/episode numbers) and the series
  /// name are forwarded so Jellyfin can match the item even when the file
  /// path is mounted under a different root.
  Future<void> playEpisode(
    BuildContext context,
    WidgetRef ref, {
    required Episode episode,
  }) async {
    if (!_ensureJellyfinConfigured(context, ref)) return;

    final episodeFile =
        episode.episodeFile ?? await _resolveEpisodeFile(ref, episode);
    final filePath = episodeFile?.path?.trim();
    if (filePath == null || filePath.isEmpty) {
      logger.warning(
        '[$_logPrefix] Episode ${episode.episodeLabel} has no file path to '
        'play',
      );
      if (context.mounted) {
        context.showErrorSnackBar(context.l10n.playbackNoEpisodeFile);
      }
      return;
    }

    final series = episode.series ?? await _resolveEpisodeSeries(ref, episode);
    if (!context.mounted) return;

    await playFile(
      context,
      ref,
      filePath: filePath,
      title: _episodeTitle(episode, context.l10n),
      seriesTvdbId: series?.tvdbId,
      episodeTvdbId: episode.tvdbId,
      seasonNumber: episode.seasonNumber,
      episodeNumber: episode.episodeNumber,
      seriesName: series?.title,
      isEpisode: true,
    );
  }

  /// Fetches the media file of [episode] when the episode listing did not
  /// embed it (`episodeFileId` is set but `episodeFile` is null).
  ///
  /// Returns null when there is nothing to fetch or the fetch fails — the
  /// caller then surfaces the usual "no playable file" error.
  Future<MediaFile?> _resolveEpisodeFile(WidgetRef ref, Episode episode) async {
    final fileId = episode.episodeFileId;
    if (fileId == null) return null;
    try {
      return await ref.read(episodeFileProvider(fileId).future);
    } catch (error, stackTrace) {
      logger.error(
        '[$_logPrefix] Failed to load file $fileId of episode '
        '${episode.episodeLabel}',
        error,
        stackTrace,
      );
      return null;
    }
  }

  /// Fetches the series of [episode] when the episode listing did not embed
  /// it, so Jellyfin still receives the `seriesTvdbId` / `seriesName` hints.
  ///
  /// Returns null on failure; path matching in Jellyfin still works without
  /// the hints.
  Future<Series?> _resolveEpisodeSeries(WidgetRef ref, Episode episode) async {
    try {
      return await ref.read(seriesDetailsProvider(episode.seriesId).future);
    } catch (error, stackTrace) {
      logger.warning(
        '[$_logPrefix] Failed to load series ${episode.seriesId} of episode '
        '${episode.episodeLabel}',
        error,
        stackTrace,
      );
      return null;
    }
  }

  /// Low-level launch pipeline shared by [playMovie] and [playEpisode]:
  /// status dialog → authenticate → resolve → session → navigate to the
  /// player route.
  ///
  /// Returns the outcome so callers (and tests) can distinguish "not found
  /// in Jellyfin" from an unexpected failure.
  Future<PlaybackLaunchResult> playFile(
    BuildContext context,
    WidgetRef ref, {
    required String filePath,
    String? title,
    int? productionYear,
    int? tmdbId,
    String? imdbId,
    int? seriesTvdbId,
    int? episodeTvdbId,
    int? seasonNumber,
    int? episodeNumber,
    String? seriesName,
    required bool isEpisode,
  }) async {
    // Captured before the first await, while [context] is still mounted.
    final l10n = context.l10n;
    if (!_ensureJellyfinConfigured(context, ref)) {
      return PlaybackLaunchFailure(l10n.playbackNoJellyfin);
    }

    final instance = ref.read(currentJellyfinInstanceProvider)!;
    final jellyfin = serviceFor(instance);
    // Captured before the first await: `ref` is unusable once the caller's
    // widget is disposed, but the expiry flag must still be recorded.
    final sessionExpired = ref.read(jellyfinSessionExpiredProvider.notifier);
    final displayTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : filePath;

    final preparation = _PlaybackPreparation(context);

    try {
      await jellyfin.authenticate();
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      preparation.update(l10n.playbackSearchingLibrary);
      final item = await jellyfin.resolvePlayableItem(
        filePath: filePath,
        title: title,
        productionYear: productionYear,
        tmdbId: tmdbId,
        imdbId: imdbId,
        seriesTvdbId: seriesTvdbId,
        episodeTvdbId: episodeTvdbId,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        seriesName: seriesName,
        isEpisode: isEpisode,
        onProgress: (message) {
          preparation.update(switch (message) {
            'Asking Jellyfin to scan the new file...' =>
              l10n.playbackRequestingScan,
            'Waiting for Jellyfin to index the file...' =>
              l10n.playbackWaitingForIndex,
            'Jellyfin user cannot trigger a library scan' =>
              l10n.playbackScanDenied,
            _ => l10n.playbackSearchingLibrary,
          });
        },
      );

      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }

      if (item == null) {
        logger.warning(
          '[$_logPrefix] "$displayTitle" was not found in Jellyfin '
          '(file: $filePath)',
        );
        if (context.mounted) {
          context.showErrorSnackBar(l10n.playbackNotFound);
        }
        return const PlaybackTargetNotFound();
      }

      preparation.update(l10n.playbackPreparingSession);
      final session = await jellyfin.getPlaybackSession(item);
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      final request = _buildRequest(
        jellyfin,
        session: session,
        title: displayTitle,
        l10n: l10n,
      );

      preparation.finish();
      if (context.mounted) {
        final closed = context.push<void>('/player', extra: request);
        return PlaybackLaunched(request, closed: closed);
      }
      return const PlaybackLaunchCancelled();
    } on UnauthorizedError catch (error) {
      return _handleSessionExpired(
        context.mounted && !preparation.dismissed ? context : null,
        sessionExpired,
        instance,
        error,
      );
    } catch (error, stackTrace) {
      logger.error(
        '[$_logPrefix] Failed to launch "$displayTitle" from Jellyfin',
        SensitiveDataRedactor.redact(error.toString()),
        stackTrace,
      );
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      final reason = _describeLaunchError(error, l10n);
      if (context.mounted) {
        context.showErrorSnackBar(l10n.playbackStartFailed(reason));
      }
      return PlaybackLaunchFailure(reason);
    } finally {
      preparation.finish();
    }
  }

  /// Starts playback of an already-resolved [JellyfinItem].
  ///
  /// Used by the Continue Watching list, where [item] (including its media
  /// sources and resume position) was already fetched from Jellyfin.
  Future<PlaybackLaunchResult> playItem(
    BuildContext context,
    WidgetRef ref, {
    required JellyfinItem item,
    String? title,
  }) async {
    // Captured before the first await, while [context] is still mounted.
    final l10n = context.l10n;
    if (!_ensureJellyfinConfigured(context, ref)) {
      return PlaybackLaunchFailure(l10n.playbackNoJellyfin);
    }

    final instance = ref.read(currentJellyfinInstanceProvider)!;
    final jellyfin = serviceFor(instance);
    final sessionExpired = ref.read(jellyfinSessionExpiredProvider.notifier);
    final displayTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (item.name ?? item.id);

    final preparation = _PlaybackPreparation(context);
    try {
      await jellyfin.authenticate();
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      preparation.update(l10n.playbackPreparingSession);
      final session = await jellyfin.getPlaybackSession(item);
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      final request = _buildRequest(
        jellyfin,
        session: session,
        title: displayTitle,
        l10n: l10n,
      );
      preparation.finish();
      if (context.mounted) {
        final closed = context.push<void>('/player', extra: request);
        return PlaybackLaunched(request, closed: closed);
      }
      return const PlaybackLaunchCancelled();
    } on UnauthorizedError catch (error) {
      return _handleSessionExpired(
        context.mounted && !preparation.dismissed ? context : null,
        sessionExpired,
        instance,
        error,
      );
    } catch (error, stackTrace) {
      logger.error(
        '[$_logPrefix] Failed to launch "$displayTitle" from Jellyfin',
        SensitiveDataRedactor.redact(error.toString()),
        stackTrace,
      );
      if (preparation.dismissed || !context.mounted) {
        return const PlaybackLaunchCancelled();
      }
      final reason = _describeLaunchError(error, l10n);
      if (context.mounted) {
        context.showErrorSnackBar(l10n.playbackStartFailed(reason));
      }
      return PlaybackLaunchFailure(reason);
    } finally {
      preparation.finish();
    }
  }

  /// Describes a launch [error] for the user without its raw text.
  ///
  /// Only errors [describeError] translates are detailed; anything else may
  /// quote the stream URL and its `ApiKey` query, so it becomes the generic
  /// unknown-error message and the detail stays in the log.
  String _describeLaunchError(Object error, AppLocalizations l10n) {
    if (error is DioException || error is ApiError) {
      return describeError(error, l10n);
    }
    return l10n.errorUnknown;
  }

  /// Marks [instance] as expired and shows the re-authentication snackbar.
  PlaybackLaunchFailure _handleSessionExpired(
    BuildContext? context,
    JellyfinSessionExpiredNotifier sessionExpired,
    Instance instance,
    UnauthorizedError error,
  ) {
    logger.warning(
      '[$_logPrefix] Jellyfin session expired for instance ${instance.id}',
    );
    sessionExpired.markExpired(instance.id);
    if (context != null && context.mounted) {
      final router = GoRouter.of(context);
      final messenger = ScaffoldMessenger.of(context);
      final l10n = context.l10n;
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.playbackSessionExpired),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: l10n.playbackSignIn,
            onPressed: () => router.push('/settings/instance/${instance.id}'),
          ),
        ),
      );
    }
    return PlaybackLaunchFailure(error.message);
  }

  /// Shows the "no Jellyfin server" guard and returns whether playback can
  /// proceed. Callers normally hide the play affordances, but this protects
  /// against racing configuration changes.
  bool _ensureJellyfinConfigured(BuildContext context, WidgetRef ref) {
    final instance = ref.read(currentJellyfinInstanceProvider);
    if (instance != null) return true;
    _warnNoJellyfin();
    if (context.mounted) {
      context.showErrorSnackBar(context.l10n.playbackNoJellyfin);
    }
    return false;
  }

  /// Maps a resolved [JellyfinPlaybackSession] to the player contract.
  ///
  /// HLS is intentionally left out (Direct Play only in this iteration) and
  /// progress reporting is only wired in user mode, where Jellyfin allows
  /// watch-state writes.
  PlaybackRequest _buildRequest(
    JellyfinService jellyfin, {
    required JellyfinPlaybackSession session,
    required String title,
    required AppLocalizations l10n,
  }) {
    return PlaybackRequest(
      title: title,
      streamUrl: session.streamUrl,
      httpHeaders: session.httpHeaders,
      resumePosition: session.playbackPosition,
      audioTracks: [
        for (final stream in session.audioStreams)
          AudioTrackOption(
            index: stream.index,
            label: _trackLabel(stream, l10n),
          ),
      ],
      subtitleTracks: [
        for (final stream in session.subtitleStreams)
          SubtitleTrackOption(
            index: stream.index,
            label: _trackLabel(stream, l10n),
            isExternal: stream.isExternal,
            deliveryPath: stream.deliveryUrl,
          ),
      ],
      // The stream URL carries the access token: in user mode it is a
      // session-scoped token and acceptable to hand out, but in API-key
      // mode it is a full server admin key — never expose it to external
      // apps or the browser history.
      externalUrl: jellyfin.supportsProgressSync
          ? session.streamUrl.toString()
          : null,
      reporter: jellyfin.supportsProgressSync
          ? JellyfinPlaybackReporter(
              jellyfin,
              itemId: session.itemId,
              mediaSourceId: session.mediaSourceId,
            )
          : null,
    );
  }

  /// Formats the player title of an episode (`S01E02 · Title`).
  String _episodeTitle(Episode episode, AppLocalizations l10n) {
    return '${formatEpisodeNumber(episode.seasonNumber, episode.episodeNumber, short: true)} · ${episode.title ?? l10n.labelTba}';
  }

  /// Builds a readable track label, preferring the server-composed display
  /// title and falling back to language/codec so a track is never shown
  /// without a name.
  String _trackLabel(JellyfinMediaStream stream, AppLocalizations l10n) {
    final displayTitle = stream.displayTitle?.trim();
    if (displayTitle != null && displayTitle.isNotEmpty) {
      return displayTitle;
    }
    final title = stream.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    final parts = [
      stream.language?.trim(),
      stream.codec?.trim(),
    ].nonNulls.where((part) => part.isNotEmpty).toList();
    if (parts.isNotEmpty) return parts.join(' · ');
    return l10n.playbackTrackLabel(stream.index);
  }

  void _warnNoJellyfin() {
    logger.warning(
      '[$_logPrefix] Playback requested but no Jellyfin instance is '
      'configured',
    );
  }
}
