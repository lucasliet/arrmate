import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:arrmate/core/extensions/context_extensions.dart';
import 'package:arrmate/core/utils/series_extra_files.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/widgets/common_widgets.dart';
import 'package:arrmate/presentation/widgets/media/extra_file_card.dart';

import '../providers/series_metadata_provider.dart';

/// Extra files (subtitles, metadata, and similar) of the displayed episode.
///
/// Loads [seriesExtraFilesProvider] for the series and keeps only the items
/// whose [SeriesExtraFile.episodeFileId] matches the episode file. Episodes
/// without a file skip the request and show the empty state.
class EpisodeExtraFilesSection extends ConsumerWidget {
  /// Episode whose extras are listed.
  final Episode episode;

  /// Creates a section for [episode].
  const EpisodeExtraFilesSection({super.key, required this.episode});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final episodeFileId = episodeFileIdForExtras(episode);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.seriesExtras,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        if (episodeFileId == null)
          Center(child: Text(context.l10n.seriesNoExtraFiles))
        else
          _buildLoadedExtras(context, ref, episodeFileId),
      ],
    );
  }

  /// Renders loading, error, empty, and matching extra-file cards.
  Widget _buildLoadedExtras(
    BuildContext context,
    WidgetRef ref,
    int episodeFileId,
  ) {
    final extrasAsync = ref.watch(seriesExtraFilesProvider(episode.seriesId));

    return extrasAsync.when(
      data: (extraFiles) {
        final matching = seriesExtraFilesForEpisode(extraFiles, episodeFileId);
        if (matching.isEmpty) {
          return Center(child: Text(context.l10n.seriesNoExtraFiles));
        }
        return Column(
          children: matching
              .map((file) => ExtraFileCard.fromSeriesExtraFile(file))
              .toList(),
        );
      },
      loading: () => const LoadingIndicator(),
      error: (error, stack) => ErrorDisplay(
        message: context.l10n.seriesLoadExtraFilesFailed,
        onRetry: () => ref.refresh(seriesExtraFilesProvider(episode.seriesId)),
      ),
    );
  }
}
