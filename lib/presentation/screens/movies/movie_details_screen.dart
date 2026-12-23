import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/playback_launch_service.dart';
import '../../../../core/services/purge_service.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/media_external_links.dart';
import '../../../../domain/models/models.dart';
import '../../adaptive/content_layout.dart';
import '../../providers/data_providers.dart';
import '../../providers/instances_provider.dart';
import '../../providers/notifications_provider.dart';
import '../../providers/settings_provider.dart';
import '../../shared/providers/formatted_options_provider.dart';
import '../../shared/providers/person_library_provider.dart';
import '../../shared/widgets/media_preview_details.dart';
import '../../shared/widgets/person_library_sheet.dart';
import '../../shared/widgets/releases_sheet.dart';
import '../../shared/widgets/seeding_warning_dialog.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/media/poster_viewer.dart';
import '../../widgets/poster_network_image.dart';
import 'movie_edit_screen.dart';
import 'providers/movie_details_provider.dart';
import 'providers/movie_metadata_provider.dart';
import 'providers/movies_provider.dart';
import 'widgets/movie_metadata_section.dart';
import 'widgets/movie_poster.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../l10n/labels.dart';

/// Displays detailed information about a specific movie, including options to manage it.
class MovieDetailsScreen extends ConsumerWidget {
  final int movieId;

  const MovieDetailsScreen({super.key, required this.movieId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movieState = ref.watch(movieDetailsProvider(movieId));

    return AdaptiveLayout(
      builder: (context) {
        return Scaffold(
          body: movieState.when(
            data: (movie) => _buildContent(context, ref, movie),
            error: (error, stack) => Scaffold(
              appBar: AppBar(title: Text(context.l10n.labelError)),
              body: ErrorDisplay(
                message: describeError(error, context.l10n),
                onRetry: () => ref.refresh(movieDetailsProvider(movieId)),
              ),
            ),
            loading: () => Scaffold(
              body: LoadingIndicator(
                message: context.l10n.moviesLoadingDetails,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context, WidgetRef ref, Movie movie) {
    final isWide = ContentLayout.of(context).hasWideToolbar;
    final instance = ref.watch(currentRadarrInstanceProvider);
    final fanartImage = movie.images.where((i) => i.isFanart).firstOrNull;
    final fanartRemoteUrl = fanartImage?.remoteUrl;
    final fanartLocalUrl = fanartImage?.url;
    final theme = Theme.of(context);

    String? backgroundImageUrl;
    Map<String, String>? backgroundHeaders;

    if (fanartRemoteUrl != null) {
      backgroundImageUrl = fanartRemoteUrl;
    } else if (fanartLocalUrl != null && instance != null) {
      final instanceUrl = instance.effectiveUrl;
      backgroundImageUrl =
          '${instanceUrl.endsWith('/') ? instanceUrl.substring(0, instanceUrl.length - 1) : instanceUrl}$fanartLocalUrl';
      backgroundHeaders = instance.authHeaders;
    }

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          expandedHeight: isWide ? 360 : 300,
          pinned: true,
          iconTheme: const IconThemeData(color: Colors.white),
          flexibleSpace: FlexibleSpaceBar(
            background: Stack(
              fit: StackFit.expand,
              children: [
                if (backgroundImageUrl != null)
                  PosterNetworkImage(
                    imageUrl: backgroundImageUrl,
                    httpHeaders: backgroundHeaders,
                    fit: BoxFit.cover,
                    placeholderBuilder: (context) => const SizedBox.shrink(),
                    errorBuilder: (context) => Container(
                      color: theme.colorScheme.surfaceContainerHighest,
                    ),
                  )
                else
                  Container(color: theme.colorScheme.surfaceContainerHighest),
                // Top Vignette for AppBar icons
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.7),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.3],
                    ),
                  ),
                ),
                // Bottom Gradient overlay
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        theme.colorScheme.surface.withValues(alpha: 0.5),
                        theme.colorScheme.surface,
                      ],
                      stops: const [0.0, 0.6, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (movie.hasFile == true &&
                ref.watch(currentJellyfinInstanceProvider) != null)
              IconButton(
                icon: const Icon(Icons.play_circle_outline),
                tooltip: context.l10n.commonWatchInJellyfin,
                onPressed: () => ref
                    .read(playbackLaunchServiceProvider)
                    .playMovie(context, ref, movie: movie),
              ),
            IconButton(
              icon: const Icon(Icons.manage_search),
              tooltip: context.l10n.moviesRefreshAndScan,
              onPressed: () async {
                try {
                  await ref.read(movieControllerProvider(movieId)).rescan();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.moviesRefreshAndScanTriggered,
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.commonErrorWithDetails(
                            describeError(e, context.l10n),
                          ),
                        ),
                        backgroundColor: theme.colorScheme.error,
                      ),
                    );
                  }
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.travel_explore),
              tooltip: context.l10n.commonAutomaticSearch,
              onPressed: () async {
                try {
                  await ref
                      .read(movieControllerProvider(movieId))
                      .automaticSearch();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.l10n.commonSearchStarted)),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.commonErrorWithDetails(
                            describeError(e, context.l10n),
                          ),
                        ),
                        backgroundColor: theme.colorScheme.error,
                      ),
                    );
                  }
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.troubleshoot),
              tooltip: context.l10n.commonInteractiveSearch,
              onPressed: () {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (context) => ReleasesSheet(
                    id: movie.id,
                    isMovie: true,
                    title: movie.title,
                    originalLanguage: movie.originalLanguage?.name,
                  ),
                );
              },
            ),
            IconButton(
              icon: Icon(
                movie.monitored ? Icons.bookmark : Icons.bookmark_border,
              ),
              tooltip: movie.monitored
                  ? context.l10n.commonUnmonitor
                  : context.l10n.commonMonitor,
              onPressed: () async {
                try {
                  await ref
                      .read(movieControllerProvider(movieId))
                      .toggleMonitor(movie);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          movie.monitored
                              ? context.l10n.commonUnmonitored
                              : context.l10n.commonMonitored,
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.commonErrorWithDetails(
                            describeError(e, context.l10n),
                          ),
                        ),
                        backgroundColor: theme.colorScheme.error,
                      ),
                    );
                  }
                }
              },
            ),
            PopupMenuButton<String>(
              onSelected: (value) async {
                if (value == 'edit') {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => MovieEditScreen(movie: movie),
                    ),
                  );
                } else if (value == 'delete') {
                  await _handleDeleteMovie(context, ref, movie, theme);
                } else if (value == 'deleteFiles') {
                  await _handleDeleteMovieFiles(context, ref, movie);
                } else if (value == 'purge') {
                  await _handlePurgeMovie(context, ref, movie, theme);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'edit',
                  child: Row(
                    children: [
                      const Icon(Icons.edit),
                      const SizedBox(width: 8),
                      Text(context.l10n.commonEdit),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'deleteFiles',
                  enabled: movie.hasFile == true,
                  child: Row(
                    children: [
                      const Icon(Icons.delete_sweep),
                      const SizedBox(width: 8),
                      Text(context.l10n.commonDeleteFiles),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: [
                      const Icon(Icons.delete, color: Colors.red),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.commonDelete,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'purge',
                  child: Row(
                    children: [
                      const Icon(Icons.delete_forever, color: Colors.red),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.commonPurge,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isWide ? 32 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: isWide ? 180 : 100,
                      child: AspectRatio(
                        aspectRatio: 2 / 3,
                        child: Semantics(
                          button: true,
                          label: context.l10n.moviesViewPoster(movie.title),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(radiusMd),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: const Key('viewMoviePoster'),
                                onTap: () => showPosterViewer(
                                  context: context,
                                  title: movie.title,
                                  poster: MoviePoster(
                                    movie: movie,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                                child: MoviePoster(movie: movie),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: isWide ? 28 : 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            movie.title,
                            style:
                                (isWide
                                        ? theme.textTheme.headlineMedium
                                        : theme.textTheme.headlineSmall)
                                    ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          if (movie.year > 0) ...[
                            const SizedBox(height: 4),
                            Text(
                              '${movie.year} • ${formatRuntime(movie.runtime)}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          _buildStatusChip(context, movie),
                          const SizedBox(height: 8),
                          _buildRatings(context, movie),
                          const SizedBox(height: 12),
                          _buildExternalActions(context, movie),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                if (movie.overview != null) ...[
                  Text(
                    context.l10n.moviesOverview,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(movie.overview!, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 24),
                ],
                _buildInfoGrid(context, ref, movie),
                MediaPreviewCredits(
                  details: ref.watch(libraryMovieCreditsProvider(movieId)),
                  onPersonTap: (credit) => showPersonLibrarySheet(
                    context,
                    credit,
                    movieTmdbId: movie.tmdbId,
                  ),
                ),
                const SizedBox(height: 24),
                MovieMetadataSection(movieId: movieId),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleDeleteMovie(
    BuildContext context,
    WidgetRef ref,
    Movie movie,
    ThemeData theme,
  ) async {
    bool deleteFiles = false;
    bool addExclusion = false;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(context.l10n.moviesDeleteMovieTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.l10n.moviesDeleteMovieConfirm(movie.title)),
                const SizedBox(height: 12),
                CheckboxListTile(
                  key: const Key('deleteMovieAlsoDeleteFiles'),
                  title: Text(context.l10n.moviesAlsoDeleteFiles),
                  contentPadding: EdgeInsets.zero,
                  value: deleteFiles,
                  onChanged: (val) =>
                      setState(() => deleteFiles = val ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                CheckboxListTile(
                  key: const Key('deleteMovieAddImportExclusion'),
                  title: Text(context.l10n.moviesPreventReAdd),
                  contentPadding: EdgeInsets.zero,
                  value: addExclusion,
                  onChanged: (val) =>
                      setState(() => addExclusion = val ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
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
                child: Text(context.l10n.commonDelete),
              ),
            ],
          );
        },
      ),
    );

    if (confirm != true) return;

    try {
      await ref
          .read(movieControllerProvider(movieId))
          .deleteMovie(deleteFiles: deleteFiles, addExclusion: addExclusion);
      if (context.mounted) {
        context.pop(); // Pop details screen
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              deleteFiles
                  ? context.l10n.moviesDeletedWithFiles
                  : context.l10n.moviesDeleted,
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.moviesDeleteFailed(describeError(e, context.l10n)),
            ),
            backgroundColor: theme.colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _handleDeleteMovieFiles(
    BuildContext context,
    WidgetRef ref,
    Movie movie,
  ) async {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.commonDeleteFiles),
        content: Text(context.l10n.moviesDeleteFilesConfirm(movie.title)),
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
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    showDialog(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );

    try {
      final count = await ref
          .read(movieMetadataControllerProvider(movieId))
          .deleteAllFiles();
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            count == 0
                ? l10n.moviesNoFilesToDelete
                : l10n.moviesDeletedFilesCount(count),
          ),
        ),
      );
    } catch (e) {
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.moviesDeleteFilesFailed(describeError(e, l10n))),
          backgroundColor: theme.colorScheme.error,
        ),
      );
    }
  }

  /// Purge removes the movie from Radarr (catalog + files), removes any
  /// active queue items, and deletes the source torrents (plus cross-seed
  /// duplicates) from qBittorrent with their files.
  Future<void> _handlePurgeMovie(
    BuildContext context,
    WidgetRef ref,
    Movie movie,
    ThemeData theme,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.moviesPurgeTitle),
        content: Text(context.l10n.moviesPurgeConfirm(movie.title)),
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
            child: Text(context.l10n.commonPurge),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final purgeService = ref.read(purgeServiceProvider);
    final minimumSeedingDays = ref.read(settingsProvider).minimumSeedingDays;

    SeedingAction? action;
    var approvedCrossSeedHashes = <String>{};
    try {
      action = await resolveSeedingAction(
        context: context,
        minimumSeedingDays: minimumSeedingDays,
        preview: (seconds) =>
            purgeService.previewMovie(movie.id, minimumSeedingSeconds: seconds),
      );
      if (action != null && action != SeedingAction.cancel && context.mounted) {
        final preview = await purgeService.previewMovie(
          movie.id,
          minimumSeedingSeconds: minimumSeedingDays * 86400,
        );
        if (!context.mounted) return;
        approvedCrossSeedHashes = await resolveCrossSeedApprovals(
          context: context,
          crossSeedCandidates: preview.crossSeedCandidates,
          action: action,
          minimumSeedingSeconds: minimumSeedingDays * 86400,
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.moviesPurgePreviewFailed(describeError(e, l10n))),
          backgroundColor: theme.colorScheme.error,
        ),
      );
      return;
    }

    if (action == null || action == SeedingAction.cancel) return;
    if (!context.mounted) return;

    showDialog(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );

    try {
      final result = await purgeService.purgeMovieWithAction(
        movie.id,
        action: action,
        minimumSeedingSeconds: minimumSeedingDays * 86400,
        approvedCrossSeedHashes: approvedCrossSeedHashes,
      );
      navigator.pop();
      ref.invalidate(moviesProvider);
      ref.read(notificationActionsProvider.notifier).refresh();
      if (context.mounted) {
        context.pop();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              result.formatSummary(label: l10n.moviesPurged, l10n: l10n),
            ),
          ),
        );
      }
    } catch (e) {
      navigator.pop();
      // The movie may already be gone from the catalog when the purge fails.
      ref.invalidate(moviesProvider);
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.moviesPurgeFailed(describeError(e, l10n))),
          backgroundColor: theme.colorScheme.error,
        ),
      );
    }
  }

  Widget _buildStatusChip(BuildContext context, Movie movie) {
    Color color;
    final l10n = context.l10n;
    String label = movie.status.localizedLabel(l10n);

    if (movie.isDownloaded) {
      color = Colors.green;
      label = l10n.labelDownloaded;
    } else if (!movie.monitored) {
      color = Colors.grey;
      label = l10n.commonUnmonitored;
    } else if (movie.isAvailable) {
      color = Colors.red;
      label = l10n.labelMissing;
    } else {
      color = Colors.blue;
      label = movie.status.localizedLabel(l10n);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildRatings(BuildContext context, Movie movie) {
    final ratings = movie.ratings;
    if (ratings == null) return const SizedBox();

    return Wrap(
      spacing: 12,
      runSpacing: 6,
      children: [
        if (ratings.rottenTomatoes?.value case final value? when value > 0)
          _buildRatingBadge(
            context,
            icon: Icons.local_movies_outlined,
            color: value >= 60 ? Colors.red : Colors.green,
            label: 'RT',
            value: '${value.round()}%',
          ),
        if (ratings.imdb?.value case final value? when value > 0)
          _buildRatingBadge(
            context,
            icon: Icons.star,
            color: Colors.amber,
            label: 'IMDb',
            value: value.toStringAsFixed(1),
          ),
        if (ratings.tmdb?.value case final value? when value > 0)
          _buildRatingBadge(
            context,
            icon: Icons.movie_outlined,
            color: Colors.blue,
            label: 'TMDb',
            value: '${(value * 10).round()}%',
          ),
        if (ratings.metacritic?.value case final value? when value > 0)
          _buildRatingBadge(
            context,
            icon: Icons.assessment_outlined,
            color: Colors.green,
            label: 'Metacritic',
            value: value.round().toString(),
          ),
        if (ratings.trakt?.value case final value? when value > 0)
          _buildRatingBadge(
            context,
            icon: Icons.favorite_outline,
            color: Colors.redAccent,
            label: 'Trakt',
            value: '${(value * 10).round()}%',
          ),
      ],
    );
  }

  Widget _buildRatingBadge(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String label,
    required String value,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 4),
        Text('$label $value', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  Widget _buildExternalActions(BuildContext context, Movie movie) {
    final trailerUri = MediaExternalLinks.youTubeTrailer(
      movie.youTubeTrailerId,
    );
    final links = MediaExternalLinks.movie(
      title: movie.title,
      imdbId: movie.imdbId,
    );

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (trailerUri != null)
          ActionChip(
            key: const Key('openMovieTrailer'),
            avatar: const Icon(Icons.play_circle_outline, size: 18),
            label: Text(context.l10n.moviesTrailer),
            onPressed: () => _openExternalUri(context, trailerUri),
          ),
        for (final link in links)
          ActionChip(
            avatar: const Icon(Icons.open_in_new, size: 18),
            label: Text(link.label),
            onPressed: () => _openExternalUri(context, link.uri),
          ),
      ],
    );
  }

  Future<void> _openExternalUri(BuildContext context, Uri uri) async {
    try {
      if (uri.scheme != 'https') {
        throw const FormatException('Only HTTPS links are supported');
      }
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw StateError('Unable to open link');
      }
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.moviesOpenLinkFailed(
              describeError(error, context.l10n),
            ),
          ),
        ),
      );
    }
  }

  Widget _buildInfoGrid(BuildContext context, WidgetRef ref, Movie movie) {
    final qualityProfilesAsync = ref.watch(movieQualityProfilesProvider);
    final qualityProfileLabel = qualityProfilesAsync.maybeWhen(
      data: (profiles) =>
          profiles
              .where((p) => p.id == movie.qualityProfileId)
              .firstOrNull
              ?.name ??
          movie.qualityProfileId.toString(),
      orElse: () => movie.qualityProfileId.toString(),
    );

    final l10n = context.l10n;
    final items = [
      if (movie.studio != null) _InfoItem(l10n.moviesInfoStudio, movie.studio!),
      _InfoItem(l10n.commonStatus, movie.status.localizedLabel(l10n)),
      _InfoItem(l10n.commonQualityProfile, qualityProfileLabel),
      if (movie.sizeOnDisk != null && movie.sizeOnDisk! > 0)
        _InfoItem(l10n.commonSize, formatBytes(movie.sizeOnDisk!)),
      if (movie.path != null) _InfoItem(l10n.moviesInfoPath, movie.path!),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = ContentLayout(constraints.maxWidth).infoColumnCount;
        final itemWidth = (constraints.maxWidth - 16 * (columns - 1)) / columns;
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: items.map((item) {
            return SizedBox(
              width: itemWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.value,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _InfoItem {
  final String label;
  final String value;
  _InfoItem(this.label, this.value);
}
