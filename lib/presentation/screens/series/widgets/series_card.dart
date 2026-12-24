import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../domain/models/models.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../adaptive/content_layout.dart';
import '../../../widgets/queue_status_indicator.dart';
import 'series_poster.dart';

/// A card widget displaying a series poster and status, utilized in grid view.
class SeriesCard extends StatelessWidget {
  final Series series;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool isSelected;

  const SeriesCard({
    super.key,
    required this.series,
    this.onTap,
    this.onLongPress,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final isLargePoster = ContentLayout(
          constraints.maxWidth,
        ).hasLargePoster;
        return Semantics(
          selected: isSelected,
          container: true,
          child: Card(
            clipBehavior: Clip.antiAlias,
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
              side: isSelected
                  ? BorderSide(color: theme.colorScheme.primary, width: 3)
                  : BorderSide.none,
            ),
            color: isSelected
                ? theme.colorScheme.primaryContainer.withValues(alpha: 0.3)
                : null,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Stack(
                children: [
                  Positioned.fill(child: SeriesPoster(series: series)),
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.5),
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.8),
                          ],
                          stops: const [0.0, 0.2, 0.6, 1.0],
                        ),
                      ),
                    ),
                  ),
                  _buildStatusIcons(context),
                  Positioned(
                    left: isLargePoster ? 12 : 8,
                    right: isLargePoster ? 12 : 8,
                    bottom: isLargePoster ? 12 : 8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          series.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: isLargePoster ? 15 : 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${series.year} • '
                          '${context.l10n.seriesSeasonCount(series.seasonCount)}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: isLargePoster ? 12 : 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusIcons(BuildContext context) {
    return Positioned(
      top: 6,
      left: 6,
      right: 6,
      child: Row(
        children: [
          if (series.monitored)
            const Icon(Icons.bookmark, size: 20, color: Colors.white)
          else
            Icon(
              Icons.bookmark_border,
              size: 20,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          const Spacer(),
          if (series.isDownloaded)
            const Icon(Icons.check_circle, size: 20, color: Colors.white)
          else if (series.monitored)
            if (series.isWaiting)
              const Icon(Icons.access_time, size: 20, color: Colors.white)
            else
              const Icon(Icons.cancel_outlined, size: 20, color: Colors.white)
          else
            const SizedBox(),
          const SizedBox(width: 4),
          QueueStatusIndicator(seriesId: series.id),
        ],
      ),
    );
  }
}
