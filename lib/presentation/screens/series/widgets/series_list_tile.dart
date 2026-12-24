import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../../../core/utils/formatters.dart';
import '../../../../domain/models/models.dart';
import '../../../widgets/queue_status_indicator.dart';
import '../../../widgets/poster_network_image.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../l10n/labels.dart';

/// A list tile widget for displaying series details in a list view.
class SeriesListTile extends StatelessWidget {
  const SeriesListTile({
    super.key,
    required this.series,
    this.onTap,
    this.onLongPress,
    this.isSelected = false,
  });

  final Series series;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Semantics(
      selected: isSelected,
      container: true,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(bottom: 8),
        shape: RoundedRectangleBorder(
          side: isSelected
              ? BorderSide(color: theme.colorScheme.primary, width: 2)
              : BorderSide.none,
        ),
        color: isSelected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.3)
            : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Row(
            children: [
              SizedBox(width: 80, height: 120, child: _buildPoster(context)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildIcons(context),
                      const SizedBox(height: 4),
                      Text(
                        series.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      _buildSubtitle(context),
                      const SizedBox(height: 4),
                      _buildInfo(context),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPoster(BuildContext context) {
    final posterUrl = series.remotePoster;

    if (posterUrl == null) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(
          Icons.tv_outlined,
          size: 32,
          color: Theme.of(context).colorScheme.outline,
        ),
      );
    }

    return PosterNetworkImage(
      imageUrl: posterUrl,
      fit: BoxFit.cover,
      placeholderBuilder: (context) => Shimmer.fromColors(
        baseColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        highlightColor: Theme.of(context).colorScheme.surface,
        child: Container(color: Colors.white),
      ),
      errorBuilder: (context) => Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(
          Icons.tv_outlined,
          size: 32,
          color: Theme.of(context).colorScheme.outline,
        ),
      ),
    );
  }

  Widget _buildSubtitle(BuildContext context) {
    final theme = Theme.of(context);
    final year = series.localizedYearLabel(context.l10n);
    final runtime = series.runtime > 0 ? formatRuntime(series.runtime) : null;

    return Row(
      children: [
        Text(
          year,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (runtime != null && runtime.isNotEmpty) ...[
          Text(
            ' • ',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            runtime,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildInfo(BuildContext context) {
    final theme = Theme.of(context);
    final size = series.statistics != null && series.statistics!.sizeOnDisk > 0
        ? formatBytes(series.statistics!.sizeOnDisk)
        : null;

    return Row(
      children: [
        Text(
          context.l10n.seriesSeasonCount(series.seasonCount),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (size != null) ...[
          Text(
            ' • ',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            size,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildIcons(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Icon(
          series.monitored ? Icons.bookmark : Icons.bookmark_border,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        if (series.isDownloaded)
          const Icon(Icons.check_circle, size: 18, color: Colors.white)
        else if (series.monitored)
          if (series.isWaiting)
            Icon(
              Icons.access_time,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            )
          else
            Icon(
              Icons.cancel_outlined,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
        const SizedBox(width: 8),
        _buildStatusChip(context),
        const SizedBox(width: 4),
        QueueStatusIndicator(seriesId: series.id),
      ],
    );
  }

  Widget _buildStatusChip(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        series.status.localizedLabel(context.l10n),
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
